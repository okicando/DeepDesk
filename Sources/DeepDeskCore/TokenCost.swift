import Foundation

/// CNY fen per million tokens. The rate card is local, never fetched while reading history.
/// https://api-docs.deepseek.com/zh-cn/quick_start/pricing/
struct TokenRates: Codable, Equatable, Sendable {
    let period: DeepSeekPricingPeriod
    let hit: Int
    let miss: Int
    let output: Int

    init?(model: String, sentAt: Date?) {
        guard let sentAt else { return nil }
        period = .at(sentAt)
        let multiplier = period == .peak ? 2 : 1
        switch model {
        case "deepseek-flash", "deepseek-v4-flash", "deepseek-v4-flash-vision-exp":
            hit = 2 * multiplier
            miss = 100 * multiplier
            output = 400 * multiplier
        case "deepseek-v4-pro":
            hit = 15 * multiplier
            miss = 450 * multiplier
            output = 1_350 * multiplier
        default:
            return nil
        }
    }
}

extension DeepSeekUsage {
    // The API defines prompt_tokens = hit + miss. Derive a missing side only
    // when the other one is known. Never bill an old, unsplit prompt as a miss.
    public var cacheBreakdown: (hit: Int, miss: Int)? {
        guard promptTokens >= 0 else { return nil }
        if let hit = promptCacheHitTokens {
            guard (0...promptTokens).contains(hit) else { return nil }
            let miss = promptTokens - hit
            if let reported = promptCacheMissTokens, reported != miss { return nil }
            return (hit, miss)
        }
        if let miss = promptCacheMissTokens, (0...promptTokens).contains(miss) {
            return (promptTokens - miss, miss)
        }
        if promptTokens == 0, promptCacheMissTokens == nil { return (0, 0) }
        return nil
    }
}

/// One model request only. File parsing is billed separately from token usage.
public struct TokenCost: Equatable, Sendable {
    public struct Charge: Equatable, Sendable {
        public let tokens: Int
        public let pricePerMillion: Decimal
        public var amount: Decimal { Decimal(tokens) * pricePerMillion / 1_000_000 }

        fileprivate init(tokens: Int, fenPerMillion: Int) {
            self.tokens = tokens
            pricePerMillion = Decimal(fenPerMillion) / 100
        }
    }

    public let period: DeepSeekPricingPeriod
    public let cacheHit: Charge
    public let cacheMiss: Charge
    public let output: Charge
    public var total: Decimal { cacheHit.amount + cacheMiss.amount + output.amount }

    init?(usage: DeepSeekUsage, rates: TokenRates) {
        guard let counts = usage.cacheBreakdown, usage.completionTokens >= 0,
              usage.totalTokens >= usage.promptTokens,
              usage.totalTokens - usage.promptTokens == usage.completionTokens else { return nil }
        period = rates.period
        cacheHit = Charge(tokens: counts.hit, fenPerMillion: rates.hit)
        cacheMiss = Charge(tokens: counts.miss, fenPerMillion: rates.miss)
        output = Charge(tokens: usage.completionTokens, fenPerMillion: rates.output)
    }
}
