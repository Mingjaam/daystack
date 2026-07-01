import SwiftUI
import UIKit

extension View {
    func dayStackLiftedAboveKeyboard(when isActive: Bool, clearance: CGFloat = 14) -> some View {
        modifier(KeyboardLiftModifier(isActive: isActive, clearance: clearance))
    }
}

private struct KeyboardLiftModifier: ViewModifier {
    let isActive: Bool
    let clearance: CGFloat

    @State private var viewFrame: CGRect = .zero
    @State private var keyboardFrame: CGRect = .zero

    private var liftOffset: CGFloat {
        guard isActive, keyboardFrame.height > 0 else { return 0 }
        let targetBottom = keyboardFrame.minY - clearance
        guard viewFrame.maxY > targetBottom else { return 0 }
        return min(viewFrame.maxY - targetBottom, keyboardFrame.height + 80)
    }

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .preference(key: KeyboardLiftFramePreferenceKey.self, value: proxy.frame(in: .global))
                }
            )
            .onPreferenceChange(KeyboardLiftFramePreferenceKey.self) { frame in
                viewFrame = frame
            }
            .offset(y: -liftOffset)
            .zIndex(isActive ? 20 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.88), value: liftOffset)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                keyboardFrame = Self.keyboardFrame(from: notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardFrame = .zero
            }
    }

    private static func keyboardFrame(from notification: Notification) -> CGRect {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return .zero
        }
        return frame
    }
}

private struct KeyboardLiftFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}
