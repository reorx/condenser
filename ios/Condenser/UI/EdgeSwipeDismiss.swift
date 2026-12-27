import SwiftUI
import CondenserKit

/// 与滚动同时识别，不用透明窄条盖住正文开头、选字和底栏按钮。
struct EdgeSwipeDismiss: ViewModifier {
    let blocked: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: EdgeSwipe.minimumDistance)
                .onEnded { value in
                    if EdgeSwipe.shouldDismiss(
                        startX: value.startLocation.x,
                        dx: value.translation.width, dy: value.translation.height,
                        blocked: blocked
                    ) {
                        dismiss()
                    }
                },
            isEnabled: !blocked
        )
    }
}
