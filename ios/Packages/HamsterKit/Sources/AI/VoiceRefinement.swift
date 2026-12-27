import Foundation

/// Cleans up dictated text with the user's own AI service. Every problem returns nil,
/// so the caller keeps the spoken text.
@MainActor
public enum VoiceRefinement {
  private static let enabledKey = "voiceAIRefinement"

  public static var isEnabled: Bool {
    get { UserDefaults.hamster.object(forKey: enabledKey) as? Bool ?? true }
    set { UserDefaults.hamster.set(newValue, forKey: enabledKey) }
  }

  private static let skipsThinkingKey = "voiceAISkipsThinking"

  public static var skipsThinking: Bool {
    get { UserDefaults.hamster.object(forKey: skipsThinkingKey) as? Bool ?? true }
    set { UserDefaults.hamster.set(newValue, forKey: skipsThinkingKey) }
  }

  /// Without a saved key, voice input stays entirely on the device.
  public static var isAvailable: Bool {
    isEnabled && (try? AISettingsStore().status().hasKey) == true
  }

  public static func refine(_ text: String) async -> String? {
    await refine(text, timeout: 8) {
      try await AIClient.shared.perform(.dictation, text: $0, skipsThinking: skipsThinking).first
    }
  }

  static func refine(
    _ text: String, timeout: TimeInterval,
    perform: @escaping @MainActor @Sendable (String) async throws -> String?
  ) async -> String? {
    let request = Task { @MainActor in try await perform(text) }
    let limit = Task {
      do { try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) } catch { return }
      request.cancel()
    }
    defer { limit.cancel() }
    let result = await withTaskCancellationHandler {
      try? await request.value
    } onCancel: {
      request.cancel()
    }
    guard !Task.isCancelled, let result else { return nil }
    return accept(result, for: text)
  }

  /// The result is inserted without a preview. A line break could send a message, and
  /// a very different length means that the model answered or summarized the text.
  static func accept(_ result: String, for text: String) -> String? {
    let line = result.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }.joined()
    guard !line.isEmpty, line.count * 3 >= text.count, line.count <= text.count * 2 + 4 else { return nil }
    return line
  }
}
