import SwiftUI

struct CaptionSurface: View {
    let frame: CaptionFrame
    var width: CGFloat = 720
    let close: () -> Void

    private var english: Bool { frame.language == "en" }
    private var size: CGFloat { CGFloat(min(18, max(12, frame.textSize))) + 5 }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                if let mic = frame.mic { caption(mic, icon: "mic.fill", label: english ? "Microphone" : "マイク") }
                if let system = frame.system {
                    if frame.mic != nil { Divider().overlay(.white.opacity(0.14)) }
                    caption(system, icon: "speaker.wave.2.fill", label: english ? "Mac audio" : "Mac の音声")
                }
                if frame.mic == nil, frame.system == nil {
                    Label(english ? "Waiting for speech…" : "発話を待っています…", systemImage: "captions.bubble")
                        .font(.system(size: size - 2)).foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .frame(width: 25, height: 25).background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(english ? "Hide floating captions" : "フローティング字幕を隠す")
            .help(english ? "Hide captions without stopping recording" : "録音を続けたまま字幕を隠す")
        }
        .foregroundStyle(.white)
        .padding(.leading, 19).padding(.trailing, 13).padding(.vertical, 13)
        .frame(width: width)
        .background(Color(white: 0.07, opacity: 0.92), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.15)))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ line: CaptionFrame.Line, icon: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).font(.system(size: size - 5)).foregroundStyle(.white.opacity(0.68))
                .frame(width: 18).accessibilityLabel(label)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: String(line.text.suffix(900))).font(.system(size: size, weight: .medium))
                if let translation = line.translation, !translation.isEmpty {
                    Text(verbatim: String(translation.suffix(900))).font(.system(size: size - 2))
                        .foregroundStyle(Color(red: 0.79, green: 0.85, blue: 1))
                }
            }
            .lineSpacing(3).lineLimit(frame.mic != nil && frame.system != nil ? 3 : 5).truncationMode(.head)
        }
    }
}
