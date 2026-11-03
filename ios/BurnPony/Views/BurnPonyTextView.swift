//
//  BurnPonyTextView.swift
//  BurnPony
//
//  UITextView wrapper replacing SwiftUI's TextEditor for the compose screen.
//  TextEditor desyncs its scroll position when large text arrives by paste
//  and is then edited: the internal content-size and caret bookkeeping fight
//  each other and the view scrolls away from the insertion point repeatedly.
//  A plain UITextView with explicit caret tracking does not have the problem.
//

import SwiftUI
import UIKit

struct BurnPonyTextView: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = UIColor(BurnPonyTheme.ink)
        view.tintColor = UIColor(BurnPonyTheme.ember)
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)

        // Tester feedback, build 3: with the keyboard up there was no
        // discoverable way out, and the keyboard covers the tab bar. A Done
        // bar directly above the keyboard is the reliable fix for a
        // representable; SwiftUI's keyboard toolbar placement is not.
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(
                title: String(localized: "Done"),
                style: .done,
                target: context.coordinator,
                action: #selector(Coordinator.dismissKeyboard)
            ),
        ]
        toolbar.sizeToFit()
        toolbar.tintColor = UIColor(BurnPonyTheme.ember)
        view.inputAccessoryView = toolbar
        context.coordinator.textView = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text {
            view.text = text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        private let parent: BurnPonyTextView
        weak var textView: UITextView?

        init(_ parent: BurnPonyTextView) { self.parent = parent }

        @objc func dismissKeyboard() {
            textView?.resignFirstResponder()
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            // Keep the caret visible after any mutation, including a large
            // paste followed by edits at the end of the text.
            let caret = textView.selectedRange
            DispatchQueue.main.async {
                textView.scrollRangeToVisible(caret)
            }
        }
    }
}
