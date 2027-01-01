import SwiftUI

struct CaptionSurface: View {
    let frame: CaptionFrame
    var width = CaptionFrame.width
    var limit = 5
    let close: () -> Void

    private var english: Bool { frame.language == "en" }
    private var size: CGFloat { CGFloat(min(18, max(12, frame.textSize))) + 5 }
    private var translationUnavailable: Bool {
        [frame.mic, frame.system].contains { lines in
            (lines ?? []).suffix(limit).contains { $0.translationFailed == true }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 14) {
                if let mic = frame.mic { caption(mic, icon: "mic.fill", label: english ? "Microphone" : "マイク") }
                if let system = frame.system {
                    if frame.mic != nil { Divider().overlay(.white.opacity(0.14)) }
                    caption(system, icon: "speaker.wave.2.fill", label: english ? "Mac audio" : "Mac の音声")
                }
                if frame.mic == nil, frame.system == nil {
                    Label(english ? "Waiting for speech…" : "発話を待っています…", systemImage: "captions.bubble")
                        .font(.system(size: size - 2)).foregroundStyle(.white.opacity(0.8))
                }
                if translationUnavailable {
                    Text(english ? "Translation unavailable. Check the translation languages on this Mac." : "翻訳を利用できません。Mac の翻訳言語を確認してください。")
                        .font(.system(size: size - 4)).foregroundStyle(.white.opacity(0.8))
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
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(width: width - 24)
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .padding(12)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ lines: [CaptionLine], icon: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).font(.system(size: size - 5)).foregroundStyle(.white.opacity(0.68))
                .frame(width: 18).accessibilityLabel(label)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(lines.indices.suffix(limit), id: \.self) { index in
                    let line = lines[index]
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: line.text)
                            .font(.system(size: size, weight: .medium))
                            .foregroundStyle(.white.opacity(line.partial ? 0.76 : 1))
                        if let translation = line.translation, !translation.isEmpty {
                            Text(verbatim: translation)
                                .font(.system(size: size - 2))
                                .foregroundStyle(Color(red: 0.42, green: 0.87, blue: 1))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .lineSpacing(3).lineLimit(3).truncationMode(.head)
        }
    }
}
