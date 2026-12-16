import AppKit
import Observation

@MainActor @Observable final class RecapImageExport {
  private(set) var preview: CGImage?
  private(set) var feedback: String?
  private var feedbackReset: Task<Void, Never>?

  func update(_ recap: RecapImage) {
    clearFeedback()
    preview = recap.render()
  }

  func copy(to pasteboard: NSPasteboard) {
    guard let data = png() else { return }
    pasteboard.clearContents()
    showFeedback(pasteboard.setData(data, forType: .png) ? "Image copied." : "Couldn’t copy the image.")
  }

  // Freeze the preview before opening the sheet. A date change while it is open can refresh the panel.
  func save(chooseDestination: () async -> URL?) async throws {
    guard let data = png(), let url = await chooseDestination() else { return }
    try data.write(to: url, options: .atomic)
    showFeedback("Image saved.")
  }

  private func png() -> Data? {
    guard let preview, let data = NSBitmapImageRep(cgImage: preview).representation(using: .png, properties: [:]) else {
      showFeedback("Couldn’t create the PNG.")
      return nil
    }
    return data
  }

  func clearFeedback() {
    feedbackReset?.cancel()
    feedback = nil
  }

  func showFeedback(_ message: String) {
    feedback = message
    AccessibilityNotification.Announcement(message).post()
    feedbackReset?.cancel()
    feedbackReset = Task { [weak self] in
      guard (try? await Task.sleep(for: .seconds(3))) != nil else { return }
      self?.feedback = nil
    }
  }
}
