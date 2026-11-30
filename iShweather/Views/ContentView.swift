import SwiftUI

struct ContentView: View {
    @State private var vm = AppViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LocationSearchBar(vm: vm)
                if let location = vm.selectedLocation {
                    Text("\(vm.forecastViewType == .daily ? "10 Day" : "Hourly") Weather — \(location.friendlyName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal)
                        .padding(.bottom, 4)
                }
                ForecastToggle(vm: vm)
                ForecastContainerView(vm: vm)
            }
            .navigationTitle("iShweather")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            // Only search needs the key. The forecast view starts its own first
            // load when it appears, so don't start a second one here.
            try? await PlacesService.shared.loadAPIKey()
        }
    }
}
