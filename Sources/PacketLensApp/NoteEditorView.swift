import PacketLensCore
import SwiftUI

struct NoteEditorView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    let flow: CaptureFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(flow.note == nil ? "添加备注" : "编辑备注")
                        .font(.system(size: 17, weight: .bold))
                    Text("\(flow.method)  \(flow.url)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }

            TextEditor(text: $model.noteDraft)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 140)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                )

            HStack {
                Text("备注仅保存在当前抓包会话中。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") {
                    model.cancelNoteEditing()
                    dismiss()
                }
                Button("保存") {
                    model.saveNote()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .focusEffectDisabled()
    }
}
