import Charts
import RSVPCore
import SwiftUI

/// The History window: summary numbers, speed and quiz trends, and one row per session.
/// It shows numbers only; source text, titles and excerpts are never stored, so never shown.
struct HistoryView: View {
    let coordinator: HistoryCoordinator
    @State private var isConfirmingDeleteAll = false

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
            String(localized: "history.deleteAll.title", defaultValue: "読書履歴をすべて削除しますか？"),
            isPresented: $isConfirmingDeleteAll,
            titleVisibility: .visible
        ) {
            Button(String(localized: "history.deleteAll.confirm", defaultValue: "削除する"), role: .destructive) {
                do {
                    try coordinator.deleteAll()
                } catch {
                    coordinator.report(.delete)
                }
            }
            Button(String(localized: "history.cancel", defaultValue: "キャンセル"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "history.deleteAll.message",
                defaultValue: "保存された読書履歴はすべて消えます。この操作は取り消せません。"
            ))
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Text(String(localized: "history.window.title", defaultValue: "読書履歴"))
                .font(.title2.bold())
            Spacer()
            Button(String(localized: "history.export", defaultValue: "CSV を書き出す")) {
                coordinator.exportCSVWithSavePanel()
            }
            Button(String(localized: "history.deleteAll", defaultValue: "すべて削除"), role: .destructive) {
                isConfirmingDeleteAll = true
            }
            .disabled(coordinator.sessions.isEmpty)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            String(localized: "history.empty.title", defaultValue: "まだ読書履歴はありません"),
            systemImage: "book.closed",
            description: Text(String(
                localized: "history.empty.description",
                defaultValue: "Reader で原文を最後まで読み終えると、ここに記録されます。"
            ))
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Metrics

    private func metrics(_ summary: ReadingHistorySummary) -> some View {
        HStack(spacing: 12) {
            metric(
                String(localized: "history.summary.sessions", defaultValue: "読んだ回数"),
                value: "\(summary.totalSessions)"
            )
            metric(
                String(localized: "history.summary.effectiveSpeed", defaultValue: "平均の実効速度（字/分）"),
                value: summary.averageEffectiveCharactersPerMinute.map { "\($0)" } ?? "—"
            )
            metric(
                String(localized: "history.summary.setting", defaultValue: "平均の設定速度（WPM）"),
                value: summary.averageWordsPerMinute.map { "\($0)" } ?? "—"
            )
            metric(
                String(localized: "history.summary.quiz", defaultValue: "直近の正答率"),
                value: summary.latestQuizAccuracy.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—"
            )
        }
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.monospacedDigit().bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: Trends

    private func trends(_ summary: ReadingHistorySummary) -> some View {
        HStack(alignment: .top, spacing: 16) {
            chartBox(String(localized: "history.chart.speed.title", defaultValue: "速度の推移")) {
                speedChart(summary)
            }
            chartBox(String(localized: "history.chart.quiz.title", defaultValue: "クイズの正答率の推移")) {
                quizChart(summary)
            }
        }
        .frame(height: 200)
    }

    private func chartBox<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private func speedChart(_ summary: ReadingHistorySummary) -> some View {
        let effectiveLabel = String(localized: "history.chart.effective", defaultValue: "実効速度（字/分）")
        let settingLabel = String(localized: "history.chart.setting", defaultValue: "設定速度（WPM）")
        let seriesLabel = String(localized: "history.chart.series", defaultValue: "系列")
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
            Text(String(localized: "history.chart.quizEmpty", defaultValue: "まだクイズを受けていません"))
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
            TableColumn(String(localized: "history.table.finishedAt", defaultValue: "読み終えた日時")) { row in
                Text(row.finishedAt, format: .dateTime.year().month().day().hour().minute())
            }
            TableColumn(String(localized: "history.table.characters", defaultValue: "文字数")) { row in
                Text(row.characterCount)
            }
            TableColumn(String(localized: "history.table.wpm", defaultValue: "設定 WPM")) { row in
                Text(row.wordsPerMinute)
            }
            TableColumn(String(localized: "history.table.effective", defaultValue: "実効（字/分）")) { row in
                Text(row.effectiveCharactersPerMinute)
            }
            TableColumn(String(localized: "history.table.readingSeconds", defaultValue: "読んだ秒数")) { row in
                Text(row.readingSeconds)
            }
            TableColumn(String(localized: "history.table.skipped", defaultValue: "飛ばした文字数")) { row in
                Text(row.skippedCharacterCount)
            }
            TableColumn(String(localized: "history.table.quiz", defaultValue: "クイズ（正解 / 出題）")) { row in
                Text(row.quiz)
            }
        }
    }

    /// Newest first.
    private var rows: [HistoryRow] {
        coordinator.sessions.enumerated().reversed().map { offset, session in
            HistoryRow(id: offset, session: session)
        }
    }
}

/// One table row, with its numbers already formatted for display.
private struct HistoryRow: Identifiable {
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
        wordsPerMinute = "\(session.wordsPerMinute)"
        effectiveCharactersPerMinute = session.effectiveCharactersPerMinute.map { "\($0)" } ?? "—"
        readingSeconds = session.readingSeconds.formatted(.number.precision(.fractionLength(0...1)))
        skippedCharacterCount = "\(session.skippedCharacterCount)"
        quiz = session.quizAttempts.isEmpty
            ? "—"
            : session.quizAttempts.map { "\($0.correctCount) / \($0.questionCount)" }.joined(separator: ", ")
    }
}
