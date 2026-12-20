import CoreGraphics

/// The split keyboard: each half laid out and tiled with its own touch targets.
extension KeyboardLayout {
    /// The split keyboard: each row's halves at the keyboard's sides with Apple's key sizes,
    /// row 2 in half a key from the side and row 3's letters a key and a half, two space bars,
    /// and touch targets that tile each half but leave the middle to no key.
    static func buildSplitKeys(
        width: CGFloat,
        metrics m: KeyboardMetrics,
        layer: KeyboardLayer,
        field: KeyboardFieldKind,
        showsGlobe: Bool,
        showsEmoji: Bool,
        inset: CGFloat,
        language: KeyboardLanguage,
        letters: KeyboardLetterLayout = .own,
        hexPlacement placement: HexKeyPlacement,
        dvorakPunctuation: Bool = false,
        commaPeriodKeys: Bool = false,
        noCommaKey: Bool = false
    ) -> (keys: [KeyboardKey], split: SplitGeometry) {
        typealias G = SplitGeometry
        // Dvorak splits like the other layouts, delete ending row 3 (Apple's split Dvorak unobserved).
        let rows = characterRows(for: layer, language: language, letters: letters, noComma: noCommaKey)
        // Settings › Labs › Dvorak punctuation: on the split keyboard, a URL, email or web search
        // field keeps its field-specific punctuation beside space, so its row 1 stays Apple's.
        let punctuation = layer == .letters && letters == .dvorak && dvorakPunctuation
        let punctuationRow = punctuation && field == .text
        // Settings › Layout › Thumb reach: both halves move in from the sides by the same amount,
        // up to leaving `SplitGeometry.minimumMiddle` between their widest rows (row 3's letters
        // start a key and a half in). The outer touch targets still run to the screen's edges.
        let naturalSpan = max(
            CGFloat(G.halves(rows[0]).left.count),
            CGFloat(G.halves(rows[1]).left.count) + 0.5,
            CGFloat(G.halves(rows[2]).left.count) + 1.5
        ) * G.pitch - G.gap
        // The extension can be narrower than the display (528 pt on the turned cover).
        // Scale both halves together, preserving the gutter even in longer alphabets.
        let available = width - 2 * (inset + m.side)
        let scale = min(1, (available - G.minimumMiddle) / (2 * naturalSpan))
        let halfSpan = naturalSpan * scale
        let p = G.pitch * scale
        let gap = G.gap * scale
        let keyWidth = G.keyWidth * scale
        let modifierWidth = G.modifierWidth * scale
        let layerSwitchWidth = G.layerSwitchWidth * scale
        let smallKeyWidth = G.smallKeyWidth * scale
        let reach = CXLayoutRuntime.thumbInset(
            reach: CXLayoutRuntime.thumbReach,
            freeMiddle: available - 2 * halfSpan
        )
        let left = inset + m.side + reach
        let right = width - inset - m.side - reach

        func rowY(_ row: Int) -> CGFloat {
            if row == numberRowIndex { return m.stripArea + m.keysTop }
            return m.stripArea + m.keysTop + m.numberRowPitch + CGFloat(row) * (m.keyHeight + m.rowGap)
        }
        var drawn: [(kind: KeyKind, row: Int, frame: CGRect, label: String, rightHalf: Bool, shifted: String?)] = []
        func add(_ kind: KeyKind, row: Int, x: CGFloat, w: CGFloat, label: String, rightHalf: Bool, shifted: String? = nil) {
            let h = row == numberRowIndex ? m.numberRowHeight : m.keyHeight
            drawn.append((kind, row, CGRect(x: x, y: rowY(row), width: w, height: h), label, rightHalf, shifted))
        }
        func addRow(_ chars: [String], row: Int, leftStart: CGFloat, rightEnd: CGFloat) -> (CGFloat, CGFloat) {
            let (l, r) = G.halves(chars)
            for (i, ch) in l.enumerated() {
                add(.character(ch), row: row, x: leftStart + CGFloat(i) * p, w: keyWidth, label: ch, rightHalf: false)
            }
            let rStart = rightEnd - CGFloat(r.count) * p + gap
            for (i, ch) in r.enumerated() {
                add(.character(ch), row: row, x: rStart + CGFloat(i) * p, w: keyWidth, label: ch, rightHalf: true)
            }
            return (leftStart + CGFloat(l.count) * p - gap, rStart)
        }

        // The number row over row 1's halves: 1 to 5 and 6 to 0 (the 123 page's symbols alike).
        let numberRow = drawsNumberRow(m)
        if numberRow {
            _ = addRow(numberRowKeys(for: layer, language: language), row: numberRowIndex, leftStart: left, rightEnd: right)
        }

        // Rows 1 and 2: row 2 sits half a key in from each side. With the experiment, comma and
        // period join row 1's left half on a pitch narrowed so that half keeps its right edge,
        // and the right half stays exactly where it was: the split gap doesn't move.
        let leftEdge: CGFloat
        let rightEdge: CGFloat
        if punctuationRow {
            let (leftChars, rightChars) = G.halves(rows[0])
            let edge = left + CGFloat(leftChars.count) * p - gap
            // The half keeps its keys, g on both halves included, and the two punctuation keys
            // take their room from the pitch.
            let chars = [",", "."] + leftChars
            let rowWidth = min(keyWidth, (edge - left + gap) / CGFloat(chars.count) - gap)
            let shifted = [",": "<", ".": ">"]
            for (i, ch) in chars.enumerated() {
                add(.character(ch), row: 0, x: left + CGFloat(i) * (rowWidth + gap), w: rowWidth, label: ch, rightHalf: false, shifted: shifted[ch])
            }
            let start = right - CGFloat(rightChars.count) * p + gap
            for (i, ch) in rightChars.enumerated() {
                add(.character(ch), row: 0, x: start + CGFloat(i) * p, w: keyWidth, label: ch, rightHalf: true)
            }
            leftEdge = edge
            rightEdge = start
        } else {
            let edges = addRow(rows[0], row: 0, leftStart: left, rightEnd: right)
            leftEdge = edges.0
            rightEdge = edges.1
        }
        _ = addRow(rows[1], row: 1, leftStart: left + p / 2, rightEnd: right - p / 2)

        // Row 3: shift (or the page switch) and delete at the sides, the middle keys a key and a
        // half in from each side.
        switch layer {
        case .letters: add(.shift, row: 2, x: left, w: modifierWidth, label: "shift", rightHalf: false)
        case .numbers: add(.layerSwitch(.symbols), row: 2, x: left, w: modifierWidth, label: "#+=", rightHalf: false)
        case .symbols: add(.layerSwitch(.numbers), row: 2, x: left, w: modifierWidth, label: "123", rightHalf: false)
        }
        _ = addRow(rows[2], row: 2, leftStart: left + 1.5 * p, rightEnd: right - 1.5 * p)
        add(.delete, row: 2, x: right - modifierWidth, w: modifierWidth, label: "delete", rightHalf: true)

        // Row 4: 123/ABC, globe?, emoji? and a space bar on the left; a space bar, the field's
        // extras, Hex (when it sits in the row) and return on the right.
        var x = left
        let switchKind: KeyKind = layer == .letters ? .layerSwitch(.numbers) : .layerSwitch(.letters)
        add(switchKind, row: 3, x: x, w: layerSwitchWidth, label: layer == .letters ? "123" : language.lettersKeyLabel, rightHalf: false)
        x += layerSwitchWidth + gap
        if showsGlobe {
            add(.globe, row: 3, x: x, w: smallKeyWidth, label: "globe", rightHalf: false)
            x += smallKeyWidth + gap
        }
        if showsEmoji {
            add(.emoji, row: 3, x: x, w: smallKeyWidth, label: "emoji", rightHalf: false)
            x += smallKeyWidth + gap
        }
        // With the experiment, a semicolon sits just before the left space bar, which keeps
        // ending where it did, where the bar holds a key and a space besides.
        var leftSpaceW = max(keyWidth, leftEdge - x)
        if punctuation, leftSpaceW >= 2 * keyWidth + gap {
            add(.character(";"), row: 3, x: x, w: keyWidth, label: ";", rightHalf: false, shifted: ":")
            x += keyWidth + gap
            leftSpaceW -= keyWidth + gap
        }
        add(.space, row: 3, x: x, w: leftSpaceW, label: "space", rightHalf: false)

        var trailing = field.keysRightOfSpace(width: smallKeyWidth)
        if !placement.isInStrip {
            trailing.append((.hex, smallKeyWidth, "hex"))
        }
        trailing.append((.returnKey, G.returnWidth * scale, "return"))
        let trailingWidth = trailing.reduce(0) { $0 + $1.1 + gap }
        let spaceRightWidth = max(keyWidth, right - rightEdge - trailingWidth)
        add(.space, row: 3, x: rightEdge, w: spaceRightWidth, label: "space", rightHalf: true)
        x = rightEdge + spaceRightWidth + gap
        for (kind, w, label) in trailing {
            add(kind, row: 3, x: x, w: w, label: label, rightHalf: true)
            x += w + gap
        }

        // Settings › Labs › Comma and period keys: a comma just left of the left half's
        // space bar and a period just right of the right half's, taking their width from the
        // bars, where each still holds a letter-wide key and a space besides it.
        if commaPeriodKeys {
            Self.addSplitCommaPeriodKeys(to: &drawn, keyWidth: keyWidth, gap: gap, comma: !noCommaKey)
        }

        // Touch targets: each half tiles from its side to half a gap past its inner key; the
        // middle between the halves is no key's.
        let top = m.stripArea - max(m.stripBottom, stripTouchBand)
        var keys: [KeyboardKey] = []
        for row in (numberRow ? [numberRowIndex] : []) + Array(0..<4) {
            let y0 = row == numberRowIndex || (row == 0 && !numberRow) ? top : rowY(row) - m.rowGap / 2
            let y1 = row == 3 ? m.totalHeight : rowY(row == numberRowIndex ? 0 : row + 1) - m.rowGap / 2
            for half in [false, true] {
                let items = drawn.filter { $0.row == row && $0.rightHalf == half }.sorted { $0.frame.minX < $1.frame.minX }
                for (i, item) in items.enumerated() {
                    let x0 = i == 0 ? (half ? item.frame.minX - gap / 2 : 0) : (items[i - 1].frame.maxX + item.frame.minX) / 2
                    let x1 = i == items.count - 1 ? (half ? width : item.frame.maxX + gap / 2) : (item.frame.maxX + items[i + 1].frame.minX) / 2
                    keys.append(KeyboardKey(
                        kind: item.kind,
                        row: row,
                        frame: item.frame,
                        hitFrame: CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0),
                        label: item.label,
                        shifted: item.shifted
                    ))
                }
            }
        }
        if placement.isInStrip {
            keys.append(stripHexKey(width: width, metrics: m, inset: inset, placement: placement))
        }
        return (keys, SplitGeometry(leftEdge: leftEdge, rightEdge: rightEdge, scale: scale))
    }
}

