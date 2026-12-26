import CoreGraphics

/// NSScreen uses a bottom-left origin. The diagram uses a top-left origin.
/// Mirrored or extremely different sizes need separate, selectable buttons.
public enum DisplayMap {
    public static func placements(_ frames: [CGRect], in size: CGSize) -> [CGRect] {
        guard !frames.isEmpty, size.width > 0, size.height > 0,
            size.width.isFinite, size.height.isFinite
        else { return [] }
        let union = frames.reduce(CGRect.null) { $0.union($1) }
        let scale = min(size.width / max(1, union.width), size.height / max(1, union.height))
        let result = frames.map { frame in
            CGRect(
                x: size.width / 2 + (frame.minX - union.midX) * scale,
                y: size.height / 2 + (union.midY - frame.maxY) * scale,
                width: frame.width * scale, height: frame.height * scale
            )
            .insetBy(dx: 2, dy: 2)
        }
        if result.enumerated().allSatisfy({ index, rect in
            rect.width >= 28 && rect.height >= 26 && rect.origin.x.isFinite && rect.origin.y.isFinite
                && result.dropFirst(index + 1).allSatisfy { !rect.intersects($0) }
        }) {
            return result
        }

        let columns = min(frames.count, max(1, Int(min(size.width, 4096) / 40)))
        let rows = (frames.count + columns - 1) / columns
        let cellWidth = min(150, size.width / CGFloat(columns))
        let cellHeight = min(96, size.height / CGFloat(rows))
        return frames.indices.map { index in
            let row = index / columns
            let column = index % columns
            let count = min(columns, frames.count - row * columns)
            let x = (size.width - CGFloat(count) * cellWidth) / 2 + CGFloat(column) * cellWidth
            let y = (size.height - CGFloat(rows) * cellHeight) / 2 + CGFloat(row) * cellHeight
            return CGRect(x: x, y: y, width: cellWidth, height: cellHeight).insetBy(dx: 3, dy: 3)
        }
    }
}
