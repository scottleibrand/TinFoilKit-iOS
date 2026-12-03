import SwiftUI

struct NWPSRiverSection: View {
    @ObservedObject var store: NWPSRiverStore
    let home: HouseholdPlace?

    var body: some View {
        Section("River conditions") {
            NavigationLink {
                NWPSRiverView(store: store, home: home)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("River gauge")
                    if let gauge = store.selectedGauge {
                        Text(gauge.name).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct NWPSRiverView: View {
    @ObservedObject var store: NWPSRiverStore
    let home: HouseholdPlace?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            List {
                if let gauge = store.selectedGauge {
                    station(gauge)
                    if let snapshot = store.snapshot {
                        readings(snapshot, at: context.date)
                    }
                }
                if let error = store.errorMessage {
                    Section {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    }
                }
                gaugePicker
            }
            .refreshable { await store.refresh(force: true) }
        }
        .navigationTitle("River gauge")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func station(_ gauge: NWPSRiverFeed.Gauge) -> some View {
        Section {
            Text(gauge.name).font(.headline)
            if let snapshot = store.snapshot {
                LabeledContent("Last successful check", value: timestamp(snapshot.checkedAt))
            } else {
                Text("No saved readings").foregroundStyle(.secondary)
            }
            Link("NOAA gauge \(gauge.id)", destination: gauge.sourceURL)
            if store.isRefreshing {
                ProgressView("Checking river conditions")
            } else {
                Button("Check river conditions", systemImage: "arrow.clockwise") {
                    Task { await store.refresh(force: true) }
                }
            }
            Button("Remove saved gauge", role: .destructive) { store.clearSelection() }
        } header: {
            Text("Selected station")
        } footer: {
            Text("Readings describe conditions at this station. Follow official alerts for flood warnings in your area.")
        }
    }

    @ViewBuilder
    private func readings(_ snapshot: NWPSRiverFeed.Snapshot, at date: Date) -> some View {
        Section("Latest observation") {
            if let observation = snapshot.observation {
                LabeledContent("Observed", value: timestamp(observation.validAt))
                sampleReadings(observation)
                if date.timeIntervalSince(observation.validAt) >= 3 * 3_600 {
                    Label("Observation is over three hours old.", systemImage: "clock")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("No observation in the saved check.").foregroundStyle(.secondary)
            }
        }
        Section("Forecast") {
            if let forecast = snapshot.forecast {
                LabeledContent("Issued", value: timestamp(forecast.issuedAt))
                let future = forecast.samples.filter { $0.validAt >= date }
                if future.isEmpty {
                    Label("Saved forecast has ended.", systemImage: "clock").foregroundStyle(.secondary)
                } else {
                    if date.timeIntervalSince(snapshot.checkedAt) >= 3_600 {
                        Label("Newer forecasts may be available.", systemImage: "clock")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(future, id: \.validAt) { sample in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(timestamp(sample.validAt)).font(.subheadline).foregroundStyle(.secondary)
                            sampleReadings(sample)
                        }
                    }
                }
            } else {
                Text("No forecast in the saved check.").foregroundStyle(.secondary)
            }
        }
    }

    private func sampleReadings(_ sample: NWPSRiverFeed.Sample) -> some View {
        ForEach(sample.readings) { reading in
            LabeledContent(reading.name, value: "\(reading.value.formatted()) \(reading.unit)")
        }
    }

    private var gaugePicker: some View {
        Section {
            if store.isFinding {
                ProgressView("Finding gauges")
            } else if let home {
                Button("Find gauges near saved Home", systemImage: "location.magnifyingglass") {
                    Task { await store.findGauges(near: home) }
                }
            } else {
                Text("Set Home in Household to find nearby gauges.").foregroundStyle(.secondary)
            }
            ForEach(store.gauges) { gauge in
                Button {
                    store.select(gauge)
                    Task { await store.refresh(force: true) }
                } label: {
                    if gauge.id == store.selectedGauge?.id {
                        Label(gauge.name, systemImage: "checkmark")
                    } else {
                        Text(gauge.name)
                    }
                }
            }
            if store.hasSearchedGauges, store.gauges.isEmpty {
                Text("NOAA returned no gauges in this search area.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Find a station")
        } footer: {
            Text("Finding stations sends NOAA a search area centered on Home rounded to two decimal places. Later checks send only the selected gauge ID.")
        }
    }

    private func timestamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
