#if DEBUG
import AppKit
import EditorKit
import SwiftUI

/// A debug build's panel for tuning, by eye, the blur under the note's bars (and a list
/// note's bar and headings held under them): how much it blurs, and how strongly the page's
/// colour is washed over it. Changes show at once; they're not kept, so the numbers it shows
/// are to be written into `BarEdgeScrollView`.
@MainActor enum BarBlurTuner {
    private static var panel: NSPanel?

    static func show() {
        if let panel { return panel.makeKeyAndOrderFront(nil) }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 150),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Bar blur"
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: TunerView())
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    private struct TunerView: View {
        @State private var radius = Double(BarEdgeScrollView.edgeBlurRadius)
        @State private var wash = Double(BarEdgeScrollView.edgeWashOpacity)

        var body: some View {
            Form {
                LabeledContent("Blur radius") {
                    HStack {
                        Slider(value: $radius, in: 0...30, step: 0.5)
                        Text(radius.formatted(.number.precision(.fractionLength(1)))).monospacedDigit().frame(width: 36, alignment: .trailing)
                    }
                }
                LabeledContent("Wash") {
                    HStack {
                        Slider(value: $wash, in: 0...1, step: 0.01)
                        Text(wash.formatted(.number.precision(.fractionLength(2)))).monospacedDigit().frame(width: 36, alignment: .trailing)
                    }
                }
                HStack {
                    Spacer()
                    Button("Reset") { radius = 10; wash = 0.6 }
                }
            }
            .padding(16)
            .frame(width: 320)
            .onChange(of: radius) { _, value in BarEdgeScrollView.edgeBlurRadius = CGFloat(value) }
            .onChange(of: wash) { _, value in BarEdgeScrollView.edgeWashOpacity = CGFloat(value) }
        }
    }
}
#endif
