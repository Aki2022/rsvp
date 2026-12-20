import Charts
import RSVPCore
import SwiftUI

/// The History window: summary numbers, speed and quiz trends, and one row per session.
/// It shows numbers only; source text, titles and excerpts are never stored, so never shown.
struct HistoryView: View {
    let coordinator: HistoryCoordinator
    @Environment(\.locale) private var locale
    @State private var isConfirmingDeleteAll = false

    private var bundle: Bundle {
        let lang: ResolvedLanguage = locale.identifier.lowercased().hasPrefix("ja") ? .japanese : .english
        return SettingsPresentation.bundle(for: lang)
    }

    var body: some View {
        let summary = ReadingHistorySummary(sessions: coordinator.sessions)

        VStack(alignment: .leading, spacing: 16) {
            header
            if let message = coordinator.lastErrorMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            if coordinator.sessions.isEmpty {
                emptyState
            } else {
                metrics(summary)
                trends(summary)
                sessionTable
            }
        }
        .padding(20)
        .frame(minWidth: 560, minHeight: 400)
        .confirmationDialog(
            Text("history.deleteAll.title"),
            isPresented: $isConfirmingDeleteAll,
            titleVisibility: .visible
        ) {
            Button("history.deleteAll.confirm", role: .destructive) {
                do {
                    try coordinator.deleteAll()
                } catch {
                    coordinator.report(.delete)
                }
            }
            Button("history.cancel", role: .cancel) {}
        } message: {
            Text("history.deleteAll.message")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text("history.window.title")
                .font(.title2.bold())
            Spacer()
            Button("history.export") {
                coordinator.exportCSVWithSavePanel()
            }
            Button("history.deleteAll", role: .destructive) {
                isConfirmingDeleteAll = true
            }
            .disabled(coordinator.sessions.isEmpty)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "history.empty.title",
            systemImage: "book.closed",
            description: Text("history.empty.description")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Metrics

    private func metrics(_ summary: ReadingHistorySummary) -> some View {
        HStack(spacing: 12) {
            metric(
                "history.summary.sessions",
                value: "\(summary.totalSessions)"
            )
            metric(
                "history.summary.effectiveSpeed",
                value: summary.averageEffectiveCharactersPerMinute.map { "\($0)" } ?? "—",
                help: "history.summary.effectiveSpeed.help"
            )
            metric(
                "history.summary.setting",
                value: summary.averageWordsPerMinute.map { "\($0)" } ?? "—"
            )
            metric(
                "history.summary.quiz",
                value: summary.latestQuizAccuracy.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—"
            )
        }
    }

    @ViewBuilder
    private func metric(_ titleKey: LocalizedStringKey, value: String, help: LocalizedStringKey? = nil) -> some View {
        let card = VStack(alignment: .leading, spacing: 4) {
            Text(titleKey)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        if let help {
            card.help(Text(help)).accessibilityHint(Text(help))
        } else {
            card
        }
    }

    // MARK: Trends

    private func trends(_ summary: ReadingHistorySummary) -> some View {
        HStack(alignment: .top, spacing: 16) {
            chartBox("history.chart.speed.title") {
                speedChart(summary)
            }
            chartBox("history.chart.quiz.title") {
                quizChart(summary)
            }
        }
        .frame(height: 200)
    }

    private func chartBox<Content: View>(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(titleKey)
                .font(.headline)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private func speedChart(_ summary: ReadingHistorySummary) -> some View {
        let effectiveLabel = String(localized: "history.chart.effective", bundle: bundle)
        let settingLabel = String(localized: "history.chart.setting", bundle: bundle)
        let seriesLabel = String(localized: "history.chart.series", bundle: bundle)
        return Chart {
            ForEach(summary.speedPoints) { point in
                if let effective = point.effectiveCharactersPerMinute {
                    LineMark(
                        x: .value("finishedAt", point.finishedAt),
                        y: .value(effectiveLabel, effective)
                    )
                    .symbol(.circle)
                    .foregroundStyle(by: .value(seriesLabel, effectiveLabel))
                }
                LineMark(
                    x: .value("finishedAt", point.finishedAt),
                    y: .value(settingLabel, point.wordsPerMinute)
                )
                .symbol(.square)
                .foregroundStyle(by: .value(seriesLabel, settingLabel))
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4))
        }
    }

    @ViewBuilder
    private func quizChart(_ summary: ReadingHistorySummary) -> some View {
        if summary.quizPoints.isEmpty {
            Text("history.chart.quizEmpty")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Chart(summary.quizPoints) { point in
                LineMark(
                    x: .value("finishedAt", point.finishedAt),
                    y: .value("accuracy", point.accuracy)
                )
                .symbol(.circle)
                PointMark(
                    x: .value("finishedAt", point.finishedAt),
                    y: .value("accuracy", point.accuracy)
                )
            }
            .chartYScale(domain: 0...1)
            .chartYAxis {
                AxisMarks(format: FloatingPointFormatStyle<Double>.Percent.percent)
            }
        }
    }

    // MARK: Session table

    private var sessionTable: some View {
        Table(rows) {
            column(.finishedAt)
            column(.characters)
            column(.wordsPerMinute)
            column(.effective)
            column(.readingSeconds)
            column(.skipped)
            column(.quiz)
        }
    }

    /// One table column. The visible header and each cell's accessibility label are the same title, and the
    /// cell's accessibility value is its text: VoiceOver gets "Setting WPM, 300" for a cell, not just "300".
    /// (The `AXColumn` objects themselves cannot carry a title; the header buttons already do.)
    private func column(_ column: HistoryColumn) -> some TableColumnContent<HistoryRow, Never> {
        let title = column.title(in: bundle)
        return TableColumn(title) { row in
            let text = row.text(for: column, locale: locale)
            Text(verbatim: text)
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityValue(Text(verbatim: text))
        }
    }

    /// Newest first.
    private var rows: [HistoryRow] {
        coordinator.sessions.enumerated().reversed().map { offset, session in
            HistoryRow(id: offset, session: session)
        }
    }
}

/// The session table's columns, in display order. The catalog key of the visible header lives here, so the
/// header, each cell's accessibility label and the tests all read the same thing.
enum HistoryColumn: CaseIterable {
    case finishedAt, characters, wordsPerMinute, effective, readingSeconds, skipped, quiz

    var titleKey: String {
        switch self {
        case .finishedAt: "history.table.finishedAt"
        case .characters: "history.table.characters"
        case .wordsPerMinute: "history.table.wpm"
        case .effective: "history.table.effective"
        case .readingSeconds: "history.table.readingSeconds"
        case .skipped: "history.table.skipped"
        case .quiz: "history.table.quiz"
        }
    }

    func title(in bundle: Bundle) -> String {
        String(localized: String.LocalizationValue(titleKey), bundle: bundle)
    }
}

/// One table row, with its numbers already formatted for display.
struct HistoryRow: Identifiable {
    let id: Int
    let finishedAt: Date
    let characterCount: String
    let wordsPerMinute: String
    let effectiveCharactersPerMinute: String
    let readingSeconds: String
    let skippedCharacterCount: String
    let quiz: String

    init(id: Int, session: ReadingSession) {
        self.id = id
        finishedAt = session.finishedAt
        characterCount = "\(session.characterCount)"
        wordsPerMinute = "\(session.wordsPerMinute)" + (session.speechEnabled == true ? " 🔊" : "")
        effectiveCharactersPerMinute = session.effectiveCharactersPerMinute.map { "\($0)" } ?? "—"
        readingSeconds = session.readingSeconds.formatted(.number.precision(.fractionLength(0...1)))
        skippedCharacterCount = "\(session.skippedCharacterCount)"
        quiz = session.quizAttempts.isEmpty
            ? "—"
            : session.quizAttempts.map { "\($0.correctCount) / \($0.questionCount)" }.joined(separator: ", ")
    }

    /// The text shown in one cell. `locale` formats the date, as the in-app language does for the window.
    func text(for column: HistoryColumn, locale: Locale) -> String {
        switch column {
        case .finishedAt:
            finishedAt.formatted(Date.FormatStyle().year().month().day().hour().minute().locale(locale))
        case .characters: characterCount
        case .wordsPerMinute: wordsPerMinute
        case .effective: effectiveCharactersPerMinute
        case .readingSeconds: readingSeconds
        case .skipped: skippedCharacterCount
        case .quiz: quiz
        }
    }
}
