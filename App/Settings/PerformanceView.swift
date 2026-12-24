// SPDX-License-Identifier: MIT
// Copyright (c) 2026 NOxygen59

import Charts
import ReaderCore
import SwiftUI

/// Réglages › Aide › Performances : relevés du moniteur (`PerformanceLog`), avec les tuiles du tableau de bord, d'où ils
/// viennent : ils parlent de l'app, pas de la lecture.
struct PerformanceView: View {
    var body: some View {
        GeometryReader { area in
            ScrollView {
                measures(wide: area.size.width >= 640)
                    .padding(20).frame(maxWidth: 980).frame(maxWidth: .infinity)
            }
        }
        .background(Atelier.canvas.ignoresSafeArea())
        .navigationTitle("Performances")
    }

    @ViewBuilder
    private func measures(wide: Bool) -> some View {
        let log = ResourceMonitor.shared.log
        VStack(alignment: .leading, spacing: DashboardView.gap) {
            Text("Relevé seulement quand le moniteur est affiché. Ce sont les mesures de Kyōkasho, pas celles de tout l'iPad.")
                .font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
            if log.days.isEmpty {
                BentoNote(String(localized: "Aucune mesure pour l'instant : affiche le moniteur pendant que tu lis."))
            } else {
                let maxCPU = log.days.map(\.maxCPU).max() ?? 0
                let maxRAM = log.days.map(\.maxRAM).max() ?? 0
                BentoPair(wide: wide,
                        BentoTile(icon: "cpu", title: String(localized: "Processeur, maximum par jour (100 % = un cœur)"),
                                  value: String(format: "%.0f %%", maxCPU), tint: Atelier.Tint.read) {
                            dailyCurve(log.days.map { ($0.day, $0.maxCPU) }, tint: Atelier.Tint.read)
                        },
                        BentoTile(icon: "memorychip", title: String(localized: "Mémoire, maximum par jour (Mo)"),
                                  value: String(format: String(localized: "%.0f Mo"), maxRAM), tint: Atelier.Tint.ai) {
                            dailyCurve(log.days.map { ($0.day, $0.maxRAM) }, tint: Atelier.Tint.ai)
                        })
                BentoTile(icon: "bolt.fill", title: String(localized: "Derniers pics de processeur"), tint: Atelier.Tint.japanese) {
                    if log.peaks.isEmpty {
                        Text(verbatim: String(format: String(localized: "Aucun pic au-dessus de %.0f %%."), PerformanceLog.peakThreshold))
                            .font(Atelier.font(13)).foregroundStyle(Atelier.textSecondary)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(log.peaks.suffix(10).reversed()), id: \.start) { peakRow($0) }
                        }
                    }
                }
            }
        }
    }

    private func dailyCurve(_ points: [(Date, Double)], tint: Color) -> some View {
        Chart {
            ForEach(points, id: \.0) { day, value in
                AreaMark(x: .value("date", day, unit: .day), y: .value("v", value))
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.4), tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.catmullRom)
                LineMark(x: .value("date", day, unit: .day), y: .value("v", value))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: DashboardView.curveWidth, lineCap: .round))
                    .interpolationMethod(.catmullRom)
                PointMark(x: .value("date", day, unit: .day), y: .value("v", value))
                    .foregroundStyle(tint)
                    .symbolSize(points.count > 14 ? 0 : 24)
            }
        }
        .chartYAxis { AxisMarks(position: .trailing) { _ in AxisGridLine().foregroundStyle(Atelier.hairline); AxisValueLabel() } }
    }

    private func peakRow(_ peak: PerformancePeak) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: String(format: "%.0f %%", peak.maxCPU)).font(Atelier.font(15, weight: .semibold))
                Text(verbatim: String(format: String(localized: "moyenne %.0f %%"), peak.averageCPU)).foregroundStyle(Atelier.textSecondary)
                Text(ui: peak.inReader ? String(localized: "Dans le lecteur") : String(localized: "Hors du lecteur"))
                    .foregroundStyle(Atelier.textSecondary)
                Spacer()
                Text(peak.start, format: .dateTime.day().month().hour().minute()).foregroundStyle(Atelier.textTertiary)
            }
            partLine(String(localized: "Fil principal (interface)"), peak.mainThreadCPU)
            if !peak.activitySeconds.isEmpty {
                Text("Temps processeur des travaux, crédité à leur fin, jusqu'au premier relevé après le pic :").foregroundStyle(Atelier.textTertiary)
                ForEach(peak.activitySeconds.sorted { $0.value > $1.value }, id: \.key) { kind, seconds in
                    HStack {
                        Text(ui: ActivityCenter.Kind(rawValue: kind)?.title ?? kind)
                        Spacer()
                        Text(verbatim: String(format: String(localized: "%.1f s"), seconds)).foregroundStyle(Atelier.textSecondary)
                    }
                }
            }
            Text(verbatim: String(format: String(localized: "%lld s · %.0f Mo · %.0f i/s au plus bas"), peak.seconds, peak.ramMB, peak.lowestFPS))
                .foregroundStyle(Atelier.textTertiary)
        }
        .font(Atelier.font(12))
    }

    private func partLine(_ title: String, _ value: Double) -> some View {
        HStack {
            Text(ui: title)
            Spacer()
            Text(verbatim: String(format: "%.0f %%", value)).foregroundStyle(Atelier.textSecondary)
        }
    }
}
