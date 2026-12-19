import Foundation

/// The picker and the title generator share the same template copy.
public enum OfficeTemplate: String, CaseIterable, Sendable {
    case contract = "合同审阅"
    case report = "财报分析"
    case timeline = "案情梳理"
    case meeting = "会议纪要"

    public var prompt: String {
        switch self {
        case .contract:
            return "请从我方角度审阅以下合同。先询问缺失的签约立场和适用法域，再按风险排序，列出条款原文、潜在影响、建议改写和待确认事项。\n\n"
        case .report:
            return "请分析以下财务资料，列出报告期、币种、单位和口径，比较收入、利润与经营现金流，展示计算过程并标注数据来源。将异常和待核实的原因分开列出。\n\n"
        case .timeline:
            return "请按时间整理以下案情，列出各方主张、争议焦点、对应证据与材料缺口，区分已证实的事实和当事人陈述，不推定缺失的事实。\n\n"
        case .meeting:
            return "请将以下会议记录整理为讨论要点、已定事项、未决问题和行动清单。逐项标明负责人和截止时间，未明确的内容标注为待确认。\n\n"
        }
    }
}

enum ConversationTitle {
    private static let limit = 38
    private static let markers = ["【材料】", "[材料]"]
    private static let templates = Dictionary(uniqueKeysWithValues: OfficeTemplate.allCases.map {
        ($0.prompt.trimmingCharacters(in: .whitespacesAndNewlines), $0.rawValue)
    })

    static func firstLine(of question: String) -> String {
        String(question.prefix(limit).prefix(while: { !$0.isNewline }))
    }

    static func isPlaceholder(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return markers.contains(trimmed) || isPageLabel(trimmed)
            || templates.keys.contains { firstLine(of: $0) == trimmed }
    }

    static func suggest(for question: String) -> String {
        let original = firstLine(of: question)
        guard isPlaceholder(original) || markers.contains(where: { question.contains($0) }) else {
            return original
        }

        let lines = question.split(whereSeparator: \.isNewline)
        let marker = lines.firstIndex { markers.contains($0.trimmingCharacters(in: .whitespaces)) }
        let first = lines.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let template = templates[first]
        guard marker != nil || template != nil || (lines.count > 1 && isPageLabel(first)) else {
            return original
        }

        // Prefer the material over a generic instruction prepended by the user.
        // Use only reviewed prompt text. File names and source paths are not needed.
        let start = marker.map { $0 + 1 } ?? 1
        var pageNumber: String?
        for line in lines.dropFirst(start) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !markers.contains(trimmed), !isPageLabel(trimmed),
                  templates[trimmed] == nil else { continue }

            let text = trimmed.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "*").union(.whitespaces))
            guard text.contains(where: { $0.isLetter || $0.isNumber }),
                  !text.hasPrefix("/"), !text.hasPrefix("~/"), !text.hasPrefix("file://"),
                  text.range(of: #"^[A-Za-z]:[/\\]"#, options: .regularExpression) == nil else { continue }
            // A PDF's own page counter may follow the page tag added by DocumentReader.
            if text.range(of: #"^(?:[-–—]\s*)?\d{1,3}(?:\s*/\s*\d{1,3})?(?:\s*[-–—])?$"#,
                          options: .regularExpression) != nil {
                pageNumber = pageNumber ?? text
                continue
            }
            return String(text.prefix(limit))
        }
        return template ?? pageNumber ?? (isPlaceholder(original) ? "导入材料" : original)
    }

    private static func isPageLabel(_ line: String) -> Bool {
        line.contains("页") && line.range(
            of: #"^[【\[]?\s*第\s*[0-9]+\s*页(?:\s*共\s*[0-9]+\s*页)?\s*[】\]]?$"#,
            options: .regularExpression
        ) != nil
    }
}
