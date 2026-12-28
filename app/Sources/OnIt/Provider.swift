import Foundation

enum Provider: String, CaseIterable, Identifiable {
    case openai, claude, gemini, deepseek

    var id: String { rawValue }
    var name: String { ["openai": "OpenAI", "claude": "Claude", "gemini": "Gemini", "deepseek": "DeepSeek"][rawValue]! }
    var company: String { self == .claude ? "Anthropic" : self == .gemini ? "Google" : name }

    enum Check { case works, rejected, unreachable(String) }

    /// Lists the provider's models, which costs nothing and fails without a good key.
    func check(_ key: String) async -> Check {
        let address = switch self {
        case .openai: "https://api.openai.com/v1/models"
        case .claude: "https://api.anthropic.com/v1/models"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai/models"
        case .deepseek: "https://api.deepseek.com/models"
        }
        var request = URLRequest(url: URL(string: address)!, timeoutInterval: 15)
        if self == .claude {
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200: return .works
            // Google answers 400 to a key it doesn't know.
            case 400, 401, 403: return .rejected
            default: return .unreachable("\(company) answered with error \(status). Try again in a minute")
            }
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }
}
