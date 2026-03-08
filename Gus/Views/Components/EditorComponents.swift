import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Section Helper

struct EditorSection<Content: View>: View {
    let title: String
    let help: String?
    let content: Content

    init(_ title: String, help: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.help = help
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let help {
                    Image(systemName: "questionmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                        .help(help)
                }
            }
            content
        }
    }
}

// MARK: - Block Duration Stepper

struct BlockStepper: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text("\(value)m")
                    .font(.body.monospacedDigit())
                    .frame(width: 44, alignment: .trailing)
                Stepper("", value: $value, in: range, step: step)
                    .labelsHidden()
            }
        }
    }
}

// MARK: - Icon Type Selector Section

struct IconTypeSelectorSection: View {
    @Binding var iconType: String
    @Binding var colorHex: String
    @Binding var iconEmoji: String
    @Binding var logoData: Data?
    @State private var showingColorPicker = false
    @FocusState private var emojiFieldFocused: Bool

    private let boxSize: CGFloat = 80
    private let iconSize: CGFloat = 40

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(hex: colorHex) },
            set: { newColor in
                if let hex = newColor.toHex() {
                    colorHex = hex
                }
            }
        )
    }

    var body: some View {
        HStack(spacing: 12) {
            // Logo box
            iconBox(type: "logo", label: "Logo") {
                if let logoData, let nsImage = NSImage(data: logoData) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 24))
                        .foregroundStyle(.secondary)
                }
            } action: {
                if iconType == "logo" {
                    chooseLogoFile()
                } else {
                    iconType = "logo"
                }
            }
            .onDrop(of: [.image], isTargeted: nil) { providers in
                iconType = "logo"
                return handleLogoDrop(providers: providers)
            }

            // Color box
            iconBox(type: "circle", label: "Color") {
                Circle()
                    .fill(Color(hex: colorHex))
                    .frame(width: iconSize, height: iconSize)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 1))
            } action: {
                if iconType == "circle" {
                    showingColorPicker.toggle()
                } else {
                    iconType = "circle"
                }
            }
            .popover(isPresented: $showingColorPicker) {
                VStack(spacing: 8) {
                    ColorPicker("Project Color", selection: colorBinding, supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 200)
                    HStack(spacing: 8) {
                        TextField("#hex", text: $colorHex)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)
                            .font(.caption.monospaced())
                        Circle()
                            .fill(Color(hex: colorHex))
                            .frame(width: 20, height: 20)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.2), lineWidth: 1))
                    }
                }
                .padding(12)
            }

            // Emoji box
            iconBox(type: "emoji", label: "Emoji") {
                ZStack {
                    if iconEmoji.isEmpty {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(iconEmoji)
                            .font(.system(size: iconSize * 0.85))
                    }
                    // Hidden text field to capture emoji picker input
                    TextField("", text: $iconEmoji)
                        .focused($emojiFieldFocused)
                        .frame(width: 1, height: 1)
                        .opacity(0.01)
                        .onChange(of: iconEmoji) { _, newValue in
                            if newValue.count > 1 {
                                iconEmoji = String(newValue.suffix(1))
                            }
                        }
                }
            } action: {
                if iconType == "emoji" {
                    emojiFieldFocused = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        NSApp.orderFrontCharacterPalette(nil)
                    }
                } else {
                    iconType = "emoji"
                }
            }
        }
    }

    @ViewBuilder
    private func iconBox<Content: View>(
        type: String,
        label: String,
        @ViewBuilder content: () -> Content,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 4) {
            Button(action: action) {
                VStack {
                    content()
                }
                .frame(width: boxSize, height: boxSize)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(iconType == type ? Color(hex: colorHex).opacity(0.1) : Color.primary.opacity(0.03))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(
                            iconType == type ? Color(hex: colorHex) : Color.primary.opacity(0.15),
                            lineWidth: iconType == type ? 2 : 1
                        )
                )
            }
            .buttonStyle(.plain)

            Text(label)
                .font(.caption2)
                .foregroundStyle(iconType == type ? .primary : .secondary)
        }
    }

    // MARK: - Logo file handling

    private func chooseLogoFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a project logo image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        logoData = ImageUtilities.loadAndResize(from: url)
    }

    private func handleLogoDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                guard let urlData = data as? Data,
                      let url = URL(dataRepresentation: urlData, relativeTo: nil) else { return }
                let result = ImageUtilities.loadAndResize(from: url)
                DispatchQueue.main.async { self.logoData = result }
            }
            return true
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { data, _ in
                var imageData: Data?
                if let nsImage = data as? NSImage {
                    imageData = ImageUtilities.resizeAndEncode(image: nsImage)
                } else if let rawData = data as? Data, let nsImage = NSImage(data: rawData) {
                    imageData = ImageUtilities.resizeAndEncode(image: nsImage)
                }
                if let imageData {
                    DispatchQueue.main.async { self.logoData = imageData }
                }
            }
            return true
        }

        return false
    }
}
