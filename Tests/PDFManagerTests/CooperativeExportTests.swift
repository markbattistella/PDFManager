import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import PDFManager

@Suite("Cooperative export")
@MainActor
struct CooperativeExportTests {
    private let manager = PDFManager()
    private let configuration = PDFConfiguration(
        paperSize: CGSize(width: 200, height: 200),
        paperMargin: EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
    )

    private func rows(_ count: Int) -> [CoopRow] {
        (0..<count).map { _ in CoopRow(height: 30) }
    }

    @Test("It produces the same document layout as the synchronous export")
    func matchesTheSynchronousExport() async throws {
        let items = rows(40)
        let sync = try manager.export(
            items,
            config: configuration,
            metadata: PDFMetadata(title: UUID().uuidString),
            header: { page, total in CoopHeader(currentPage: page, totalPages: total) },
            content: { CoopContent(items: $0) },
            footer: { _, _ in CoopFooter() }
        )
        defer { try? FileManager.default.removeItem(at: sync.deletingLastPathComponent()) }

        let cooperative = try await manager.export(
            items,
            config: configuration,
            metadata: PDFMetadata(title: UUID().uuidString),
            progress: { _ in },
            header: { page, total in CoopHeader(currentPage: page, totalPages: total) },
            content: { CoopContent(items: $0) },
            footer: { _, _ in CoopFooter() }
        )
        defer { try? FileManager.default.removeItem(at: cooperative.deletingLastPathComponent()) }

        let a = try #require(CGPDFDocument(sync as CFURL))
        let b = try #require(CGPDFDocument(cooperative as CFURL))
        #expect(a.numberOfPages == b.numberOfPages)
        #expect(a.numberOfPages > 1)
    }

    @Test("Progress only moves forward and finishes at one")
    func progressIsMonotonic() async throws {
        var seen: [Double] = []
        let url = try await manager.export(
            rows(40),
            config: configuration,
            metadata: PDFMetadata(title: UUID().uuidString),
            progress: { seen.append($0) },
            header: { page, total in CoopHeader(currentPage: page, totalPages: total) },
            content: { CoopContent(items: $0) },
            footer: { _, _ in CoopFooter() }
        )
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        #expect(seen.count > 2)
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(seen.last == 1)
    }

    @Test("Cancelling stops the export and leaves no file behind")
    func cancellationCleansUp() async throws {
        let title = "Cancelled \(UUID().uuidString)"
        let manager = self.manager
        let configuration = self.configuration
        let items = rows(400)
        var directory: URL?

        let task = Task { @MainActor in
            try await manager.export(
                items,
                config: configuration,
                metadata: PDFMetadata(title: title),
                progress: { _ in },
                header: { page, total in CoopHeader(currentPage: page, totalPages: total) },
                content: { CoopContent(items: $0) },
                footer: { _, _ in CoopFooter() }
            )
        }
        await Task.yield()
        task.cancel()

        await #expect(throws: CancellationError.self) {
            let url = try await task.value
            directory = url.deletingLastPathComponent()
        }
        #expect(directory == nil)
        let leftovers = try FileManager.default.contentsOfDirectory(
            at: URL.temporaryDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.lastPathComponent.hasPrefix("PDFManager-") }
            .filter { FileManager.default.fileExists(atPath: $0.appending(path: "\(title).pdf").path) }
        #expect(leftovers.isEmpty)
    }

    @Test("A header that keeps its height is not paginated twice")
    func unchangedReservationSkipsAPass() throws {
        func paginationPasses(headerGrows: Bool) throws -> Int {
            // Every pass opens with one probe of a single row, and nothing else asks for one.
            var passes = 0
            let url = try manager.export(
                rows(120),
                config: configuration,
                metadata: PDFMetadata(title: UUID().uuidString),
                header: { page, total in
                    CoopHeader(
                        currentPage: page,
                        totalPages: total,
                        height: headerGrows && total > 1 ? 40 : 20
                    )
                },
                content: { items in
                    if items.count == 1 { passes += 1 }
                    return CoopContent(items: items)
                },
                footer: { _, _ in CoopFooter() }
            )
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            return passes
        }

        // A header that grows once there is more than one page changes what is reserved, so the
        // pages are found again. A fixed one lets the first pass stand.
        #expect(try paginationPasses(headerGrows: false) == 1)
        #expect(try paginationPasses(headerGrows: true) > 1)
    }
}

private struct CoopRow: Identifiable, Sendable {
    let id = UUID()
    let height: CGFloat
}

private struct CoopHeader: PDFHeader {
    var currentPage = 1
    var totalPages = 1
    var height: CGFloat = 20
    var body: some View { Color.red.frame(height: height) }
}

private struct CoopFooter: PDFFooter {
    var body: some View { Color.blue.frame(height: 10) }
}

private struct CoopContent: PDFContent {
    let items: [CoopRow]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { Color.green.frame(height: $0.height) }
        }
    }
}
