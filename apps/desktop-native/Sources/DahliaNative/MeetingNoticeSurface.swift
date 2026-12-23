import SwiftUI

struct MeetingNoticeSurface: View {
    let notice: MeetingNotice
    let width: CGFloat
    let choose: (MeetingNotice.Action) -> Void

    private var size: CGFloat { CGFloat(min(18, max(12, notice.textSize))) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: notice.kind == .calendar ? "calendar" : "waveform")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(notice.label).font(.system(size: size - 1, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                if let dismiss = notice.actions.last {
                    Button(action: { choose(.dismiss) }) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                            .frame(width: 25, height: 25).background(.secondary.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dismiss.label)
                    .help(dismiss.label)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title).font(.system(size: size + 3, weight: .semibold)).lineLimit(3)
                Text(notice.detail).font(.system(size: size)).monospacedDigit().lineLimit(2).foregroundStyle(.secondary)
            }
            if !notice.precaution.isEmpty {
                Label(notice.precaution, systemImage: "info.circle")
                    .font(.system(size: max(12, size - 2))).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .trailing, spacing: 8) { buttons }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .font(.system(size: size, weight: .medium))
            .controlSize(.large)
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 17)
        .frame(width: width, alignment: .leading)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var buttons: some View {
        ForEach(notice.actions.dropLast().reversed(), id: \.action) { choice in
            if choice.action == .record || choice.action == .joinAndRecord {
                Button(action: { choose(choice.action) }) {
                    Label(choice.label, systemImage: "record.circle")
                }.buttonStyle(.borderedProminent)
            } else {
                Button(choice.label) { choose(choice.action) }.buttonStyle(.bordered)
            }
        }
    }
}
