import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import PDFManager

@Suite("Pagination search")
@MainActor
struct PaginationSearchTests {
    private let manager = PDFManager()

    @Test(
        "The search finds the same page size whatever it starts from",
        arguments: [1, 2, 7, 20, 21, 500]
    )
    func resultIgnoresTheEstimate(estimate: Int) throws {
        // Rows of 10 points in 200: exactly 20 fit.
        let rows = (0..<100).map { _ in SearchRow(height: 10) }
        let count = try manager.maxItemsThatFitOnPage(
            for: ArraySlice(rows),
            usableWidth: 100,
            usableHeight: 200,
            estimate: estimate
        ) { SearchContent(items: $0) }
        #expect(count == 20)
    }

    @Test("Fewer items than a page, and none that fit")
    func edges() throws {
        let few = (0..<3).map { _ in SearchRow(height: 10) }
        let all = try manager.maxItemsThatFitOnPage(
            for: ArraySlice(few),
            usableWidth: 100,
            usableHeight: 200,
            estimate: 50
        ) { SearchContent(items: $0) }
        #expect(all == 3)

        let tall = [SearchRow(height: 300)]
        let none = try manager.maxItemsThatFitOnPage(
            for: ArraySlice(tall),
            usableWidth: 100,
            usableHeight: 200,
            estimate: 1
        ) { SearchContent(items: $0) }
        #expect(none == 0)
    }

    @Test("Uneven rows paginate exactly as a linear count does")
    func unevenRowsMatchALinearCount() throws {
        let heights: [CGFloat] = (0..<300).map { CGFloat(5 + ($0 * 7) % 31) }
        let rows = heights.map { SearchRow(height: $0) }

        let pages = try manager.paginateItems(
            rows,
            availableWidth: 100,
            availableHeight: 200
        ) { SearchContent(items: $0) }

        var expected: [Int] = []
        var used: CGFloat = 0
        var count = 0
        for height in heights {
            if used + height > 200 {
                expected.append(count)
                used = 0
                count = 0
            }
            used += height
            count += 1
        }
        expected.append(count)

        #expect(pages.map(\.count) == expected)
    }

    @Test("The work grows with the document, not with its square")
    func workIsLinear() throws {
        let rows = (0..<600).map { _ in SearchRow(height: 10) }
        var laidOut = 0
        _ = try manager.paginateItems(
            rows,
            availableWidth: 100,
            availableHeight: 200
        ) { items in
            laidOut += items.count
            return SearchContent(items: items)
        }
        // A binary search over everything remaining lays out roughly 600 rows per page, 30
        // pages, so about 18,000. The outward search stays within a few times the document.
        #expect(laidOut < 600 * 6)
    }
}

private struct SearchRow: Identifiable, Sendable {
    let id = UUID()
    let height: CGFloat
}

private struct SearchContent: PDFContent {
    let items: [SearchRow]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { row in
                Color.green.frame(height: row.height)
            }
        }
    }
}
