//
//  LineNumberRulerView.swift
//  Gor
//
//  Line-number gutter for the Code view (an NSRulerView on the text view's scroll view).
//  Numbers count real lines, so a wrapped line keeps one number on its first row.
//

import Cocoa

final class LineNumberRulerView: NSRulerView {
    private weak var textView: NSTextView?
    private let numberFont: NSFont
    private let numberColor: NSColor
    private let gutterColor: NSColor
    private let separatorColor: NSColor

    /// UTF-16 offset where each line starts.
    private var lineStarts: [Int] = [0]
    private var observers: [NSObjectProtocol] = []

    init(textView: NSTextView, font: NSFont, textColor: NSColor, backgroundColor: NSColor) {
        self.textView = textView
        // Slightly smaller than the code, monospaced digits so the column stays aligned.
        self.numberFont = NSFont.monospacedDigitSystemFont(ofSize: max(font.pointSize - 1, 9), weight: .regular)
        self.numberColor = textColor.withAlphaComponent(0.45)
        self.gutterColor = backgroundColor.blended(withFraction: 0.04, of: textColor) ?? backgroundColor
        self.separatorColor = textColor.withAlphaComponent(0.12)
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)

        clientView = textView
        recalculateLines()

        if let storage = textView.textStorage {
            observers.append(NotificationCenter.default.addObserver(
                forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main
            ) { [weak self] _ in
                self?.recalculateLines()
            })
        }
        if let clipView = textView.enclosingScrollView?.contentView {
            clipView.postsBoundsChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main
            ) { [weak self] _ in
                self?.needsDisplay = true
            })
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var isFlipped: Bool { true }

    private func recalculateLines() {
        guard let string = textView?.string else { return }
        var starts = [0]
        starts.reserveCapacity(string.utf16.count / 30 + 1)
        var index = 0
        for unit in string.utf16 {
            index += 1
            if unit == 10 { starts.append(index) } // "\n"
        }
        lineStarts = starts

        // Room for the widest number plus padding.
        let digits = max(String(starts.count).count, 2)
        let digitWidth = ("8" as NSString).size(withAttributes: [.font: numberFont]).width
        let thickness = ceil(CGFloat(digits) * digitWidth + 20)
        if abs(ruleThickness - thickness) > 0.5 { ruleThickness = thickness }
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        gutterColor.setFill()
        bounds.fill()
        separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()

        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        let length = (textView.string as NSString).length
        let glyphRange = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let originY = textView.textContainerOrigin.y

        let attributes: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: numberColor]
        let rightPadding: CGFloat = 8

        var line = firstLine(atOrBefore: charRange.location)
        while line < lineStarts.count {
            let start = lineStarts[line]
            if start > NSMaxRange(charRange) { break }

            let fragment: NSRect
            if start >= length {
                // Empty last line after a trailing newline.
                fragment = layoutManager.extraLineFragmentRect
                if fragment.isEmpty { break }
            } else {
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: start)
                fragment = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            }

            let y = convert(NSPoint(x: 0, y: fragment.minY + originY), from: textView).y
            let label = "\(line + 1)" as NSString
            let size = label.size(withAttributes: attributes)
            // Center the number vertically on the first row of the line.
            let drawPoint = NSPoint(
                x: bounds.maxX - rightPadding - size.width,
                y: y + (fragment.height - size.height) / 2
            )
            label.draw(at: drawPoint, withAttributes: attributes)
            line += 1
        }
    }

    /// Index of the line containing `location` (binary search).
    private func firstLine(atOrBefore location: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= location { low = mid } else { high = mid - 1 }
        }
        return low
    }
}
