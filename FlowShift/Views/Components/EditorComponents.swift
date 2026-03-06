import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Color Swatches

let colorSwatches: [(String, String)] = [
    ("Blue", ProjectColor.blue),
    ("Green", ProjectColor.green),
    ("Pink", ProjectColor.magenta),
    ("Amber", ProjectColor.amber),
    ("Violet", ProjectColor.violet),
    ("Red", "#E53935"),
    ("Teal", "#00897B"),
    ("Orange", "#FB8C00"),
]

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

// MARK: - Logo Picker Section

struct LogoPickerSection: View {
    @Binding var logoData: Data?
    let colorHex: String

    var body: some View {
        HStack(spacing: 16) {
            // Preview / drop target
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(hex: colorHex).opacity(0.1))
                    .frame(width: 64, height: 64)
                if let logoData, let nsImage = NSImage(data: logoData) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .foregroundStyle(.secondary.opacity(0.5))
            )
            .onDrop(of: [.image], isTargeted: nil) { providers in
                handleDrop(providers: providers)
            }

            VStack(alignment: .leading, spacing: 8) {
                Button("Choose Image\u{2026}") {
                    chooseLogoFile()
                }
                .controlSize(.small)

                if logoData != nil {
                    Button("Remove") {
                        logoData = nil
                    }
                    .controlSize(.small)
                    .foregroundStyle(.red)
                }

                Text("PNG or JPEG, drag & drop supported")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func chooseLogoFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a project logo image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        logoData = ImageUtilities.loadAndResize(from: url)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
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

// MARK: - Color Picker Section

struct ColorPickerSection: View {
    @Binding var colorHex: String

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
        VStack(alignment: .leading, spacing: 6) {
            Text("Color")
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 8), count: 8), spacing: 8) {
                ForEach(colorSwatches, id: \.1) { swatch in
                    Circle()
                        .fill(Color(hex: swatch.1))
                        .frame(width: 28, height: 28)
                        .overlay(
                            Circle()
                                .strokeBorder(.white, lineWidth: colorHex == swatch.1 ? 2.5 : 0)
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(.primary.opacity(0.3), lineWidth: colorHex == swatch.1 ? 1 : 0)
                        )
                        .onTapGesture { colorHex = swatch.1 }
                        .accessibilityLabel(swatch.0)
                }
            }
            HStack(spacing: 8) {
                ColorPicker("", selection: colorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 28, height: 28)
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
    }
}
