import SwiftUI

/// Results page: sidebar (folder header + tree list) and the chart area.
struct ResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let session = model.session {
                content(session)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(model.session?.location.name ?? "Results")
        .toolbar {
            if let session = model.session {
                ToolbarItem(placement: .principal) {
                    PathBarView(session: session)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        session.goUp()
                    } label: {
                        Label("Go Up", systemImage: "chevron.up")
                    }
                    .keyboardShortcut(.upArrow, modifiers: .option)
                    .help("Go to Parent Folder (⌥↑)")
                    .disabled(!session.canGoUp)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        model.rescan()
                    } label: {
                        Label("Rescan Current Location", systemImage: "arrow.clockwise")
                    }
                    .help("Rescan Current Location (⌘R)")
                    .disabled(session.isScanning)
                }
            }
        }
        .onDisappear {
            model.leaveResults()
        }
    }

    @ViewBuilder
    private func content(_ session: ScanSession) -> some View {
        let sort = Binding(
            get: { session.sort },
            set: { session.sort = $0 }
        )

        VStack(spacing: 0) {
            if session.isFinished && !session.showAllocatedSize {
                BannerView()
                Divider()
            }

            HSplitView {
                VStack(spacing: 0) {
                    FolderHeaderView(session: session, sort: sort)
                    OutlineListView(session: session)
                }
                .frame(minWidth: 380)

                chartArea(session)
                    .frame(minWidth: 320)
            }
        }
    }

    @ViewBuilder
    private func chartArea(_ session: ScanSession) -> some View {
        ZStack {
            if session.isFinished {
                ChartContainerView(
                    session: session,
                    chartKind: Binding(
                        get: { model.chartKind },
                        set: { model.chartKind = $0 }
                    )
                )
                .transition(.opacity)
            } else {
                // Scanning: spinner + processed-entry counters only. The tree
                // and chart are built off-screen and appear complete the
                // moment the scan finishes (baobab's original behavior).
                scanProgressOverlay(session)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: session.isFinished)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvasBackground)
        .safeAreaInset(edge: .bottom) {
            chartSwitcher(session)
        }
    }

    /// Centered scanning indicator: spinner above a material capsule with the
    /// processed files/directories counts. This is the entire chart area while
    /// a scan runs — the chart itself only appears on completion.
    private func scanProgressOverlay(_ session: ScanSession) -> some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.large)
                .accessibilityLabel("Scanning")

            Text("\(Format.files(session.scannedFiles)) · \(Format.directories(session.scannedDirectories))")
                .font(.callout)
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(.primary)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 3, y: 1)
        }
    }

    private func chartSwitcher(_ session: ScanSession) -> some View {
        HStack {
            Spacer()
            Picker("Chart", selection: Binding(
                get: { model.chartKind },
                set: { model.chartKind = $0 }
            )) {
                ForEach(ChartKind.allCases) { kind in
                    Label(kind.label, systemImage: kind.systemImage)
                        .tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 320)
            .labelsHidden()
            .disabled(!session.isFinished)
            .help("Switch between the rings chart and the treemap")
            Spacer()
        }
        .padding(8)
        .background(.bar)
    }
}
