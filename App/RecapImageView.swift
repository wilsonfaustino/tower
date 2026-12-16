import AppKit
import Core
import SwiftUI
import UniformTypeIdentifiers

struct RecapImageView: View {
  let recap: RecapImage
  let chooseHighlights: () -> Void
  @State private var preview: CGImage?
  @State private var feedback: String?
  @State private var feedbackReset: Task<Void, Never>?

  var body: some View {
    VStack(spacing: Theme.Spacing.m) {
      Group {
        if let preview {
          Image(decorative: preview, scale: 1)
            .resizable().interpolation(.high).scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.banner))
            .accessibilityElement()
            .accessibilityLabel(recap.accessibilityLabel)
        } else {
          Text("Couldn’t create the image.")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      VStack(alignment: .leading, spacing: Theme.Spacing.s) {
        Button(action: chooseHighlights) {
          HStack {
            Text("Highlights").fontWeight(.medium)
            Spacer()
            Text(recap.highlights.isEmpty ? "Add up to 3" : "\(recap.highlights.count) selected")
              .foregroundStyle(Theme.textSecondary)
            Image(PanelSymbol.disclosure.rawValue).foregroundStyle(Theme.textSecondary)
          }
          .padding(.horizontal, Theme.Spacing.m)
          .frame(height: 36)
          .background(RoundedRectangle(cornerRadius: Theme.Radius.row).fill(Theme.cardFill))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Label(
          feedback ?? (recap.highlights.isEmpty ? "Only dates and totals are included." : "Check highlights for private details before sharing."),
          systemImage: feedback == nil ? "lock" : "info.circle")
          .font(Theme.Fonts.rowMeta).foregroundStyle(Theme.textSecondary)
      }
      Divider()
      HStack(spacing: Theme.Spacing.m) {
        Button { export(save: true) } label: {
          Label("Save PNG…", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        Button { export(save: false) } label: {
          Label("Copy Image", image: PanelSymbol.copy.rawValue).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
      }
      .controlSize(.large)
      .disabled(preview == nil)
    }
    .onChange(of: recap, initial: true) {
      feedback = nil
      preview = recap.render()
    }
    .onDisappear { feedbackReset?.cancel() }
  }

  private func export(save: Bool) {
    guard let preview, let data = recapPNG(preview) else {
      showFeedback("Couldn’t create the PNG.")
      return
    }
    if !save {
      showFeedback(copyRecapPNG(data, to: .general) ? "Image copied." : "Couldn’t copy the image.")
      return
    }
    guard let window = NSApp.keyWindow else {
      showFeedback("Couldn’t open the save dialog.")
      return
    }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Tower Impact.png"
    panel.canCreateDirectories = true
    panel.beginSheetModal(for: window) { response in
      guard response == .OK, let url = panel.url else { return }
      do {
        try data.write(to: url, options: .atomic)
        showFeedback("Image saved.")
      } catch {
        NSAlert(error: error).beginSheetModal(for: window)
      }
    }
  }

  private func showFeedback(_ message: String) {
    feedback = message
    AccessibilityNotification.Announcement(message).post()
    feedbackReset?.cancel()
    feedbackReset = Task {
      guard (try? await Task.sleep(for: .seconds(3))) != nil else { return }
      feedback = nil
    }
  }
}

struct RecapHighlightsView: View {
  let work: [RecapWork]
  @State var draft: RecapHighlights
  let cancel: () -> Void
  let done: (RecapHighlights) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
      ZStack {
        Text(PanelMode.highlights.title).font(Theme.Fonts.panelTitle)
        HStack {
          Button("Cancel", action: cancel)
          Spacer()
          Button("Done") { done(draft) }.disabled(!draft.canFinish)
        }
        .buttonStyle(.borderless)
      }
      .padding(.top, Theme.Spacing.m)
      Text("Choose up to three completed items. Edit the wording for this image only.")
        .font(Theme.Fonts.rowMeta).foregroundStyle(Theme.textSecondary)
      if work.isEmpty {
        Text("No completed work to highlight.").frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: Theme.Spacing.s) {
            ForEach(work) { item in
              Divider()
              row(item)
            }
          }
        }
      }
      Text("\(draft.edits.count) of \(RecapHighlights.limit) selected")
        .font(Theme.Fonts.rowMeta).foregroundStyle(Theme.textSecondary)
    }
  }

  private func row(_ item: RecapWork) -> some View {
    let selected = draft.edits[item.id] != nil
    return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
      Toggle(item.event.title, isOn: Binding(
        get: { draft.edits[item.id] != nil },
        set: { draft.select(item, selected: $0) }))
        .toggleStyle(.checkbox)
        .disabled(!selected && draft.edits.count >= RecapHighlights.limit)
      if let text = draft.edits[item.id] {
        VStack(alignment: .trailing, spacing: Theme.Spacing.xxs) {
          TextField("Highlight", text: Binding(
            get: { draft.edits[item.id] ?? "" },
            set: { draft.edit(item.id, text: $0) }))
            .onExitCommand(perform: cancel)
            .accessibilityLabel("Wording for \(item.event.title)")
          Text("\(text.count) / \(RecapHighlights.characterLimit) characters")
            .font(Theme.Fonts.legend)
            .foregroundStyle(text.count > RecapHighlights.characterLimit ? Theme.statusText(.failing) : Theme.textSecondary)
        }
        .padding(.leading, Theme.Spacing.xl)
      }
    }
  }
}
