import SwiftUI

/// The Profile tab, which replaced About: the garage (car presets) on top, settings in the middle, and what the About
/// tab showed at the bottom.
struct ProfileView: View {
    @EnvironmentObject private var recorder: Recorder
    @AppStorage("vehicle") private var vehicle = ""
    @AppStorage(Garage.key) private var garage = ""
    @AppStorage("useGoPro") private var useGoPro = true
    @AppStorage("fetchWeather") private var fetchWeather = true
    @AppStorage("guideCoasts") private var guideCoasts = true
    @State private var newCar = ""
    @State private var editing: Car?
    @State private var deleting: Car?
    @State private var profilesChanged = 0
    @FocusState private var typing: Bool

    private struct Car: Identifiable { let id: String }

    private var cars: [String] { Garage.cars(garage, current: vehicle) }

    var body: some View {
        NavigationStack {
            TerminalScreen(path: "logger/profile", command: "cat ~/.garage", status: "v" + AboutPanels.version) {
                garagePanel
                settingsPanel
                AboutPanels()
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $editing, onDismiss: { profilesChanged += 1 }) { VehicleProfileView(vehicle: $0.id) }
        .confirmationDialog("Delete \(deleting?.id ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { car in
            Button("Delete car", role: .destructive) { delete(car.id) }
        } message: { _ in
            Text("Its photo and settings go too. Runs already saved keep theirs.")
        }
    }

    private var garagePanel: some View {
        Panel(title: "Garage") {
            if cars.isEmpty {
                Text("No cars yet. Add one, and its name goes on every run's files and its details go to the dyno with every run.")
                    .foregroundStyle(Phosphor.mut)
            }
            ForEach(cars, id: \.self) { car in row(car) }
                .id(profilesChanged)
            HStack(spacing: 8) {
                TextField("", text: $newCar, prompt: Text("New car, e.g. Golf R").foregroundColor(Phosphor.mut))
                    .focused($typing)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(add)
                    .terminalField(focused: typing)
                Button("Add", action: add)
                    .buttonStyle(BracketButtonStyle())
                    .disabled(Garage.clean(newCar).isEmpty)
            }
            Text(recorder.isRecording ? "The car can't change while a run records."
                                      : "Tap a car to make it the current one. The Record screen uses the current car.")
                .font(.vtCaption).foregroundStyle(Phosphor.mut)
        }
    }

    private func row(_ car: String) -> some View {
        let current = Garage.same(car, vehicle)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { vehicle = car } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(current ? "[*]" : "[ ]").foregroundStyle(current ? Phosphor.fg : Phosphor.dim)
                    if let photo = CarPhotos.image(for: car) {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 40)
                            .clipped()
                            .overlay(Rectangle().stroke(current ? Phosphor.fg : Phosphor.dim, lineWidth: 1))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(car).foregroundStyle(current ? Phosphor.hi : Phosphor.fg)
                        Text(Garage.summary(for: car) ?? "No details yet")
                            .font(.vtCaption).foregroundStyle(Phosphor.mut)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(recorder.isRecording)
            .accessibilityLabel(car + (current ? ", current car" : ""))
            Button("Edit") { editing = Car(id: car) }.buttonStyle(BracketButtonStyle())
            Button("Del") { deleting = Car(id: car) }
                .buttonStyle(BracketButtonStyle(color: Phosphor.err))
                .disabled(recorder.isRecording && current)
                .accessibilityLabel("Delete " + car)
        }
        .font(.vtBody)
    }

    private var settingsPanel: some View {
        Panel(title: "Settings") {
            Toggle("Fetch the weather for each run", isOn: $fetchWeather).toggleStyle(BracketToggleStyle())
            Text("Sends only your location, rounded to about 1 km, to Open-Meteo.com at the start and end of a run.")
                .font(.vtCaption).foregroundStyle(Phosphor.mut)
            Toggle("Guide two coasts for drag and rolling resistance", isOn: $guideCoasts).toggleStyle(BracketToggleStyle())
            Toggle("Record GoPro video with each run", isOn: $useGoPro).toggleStyle(BracketToggleStyle())
        }
        .disabled(recorder.isRecording)
    }

    private func add() {
        let name = Garage.clean(newCar)
        guard !name.isEmpty else { return }
        var list = cars
        if let same = list.first(where: { Garage.same($0, name) }) {
            if !recorder.isRecording { vehicle = same }
        } else {
            list.append(name)
            garage = Garage.join(list)
            if vehicle.isEmpty { vehicle = name }
        }
        newCar = ""
        typing = false
    }

    private func delete(_ car: String) {
        let list = cars.filter { !Garage.same($0, car) }
        VehicleProfiles.remove(for: car)
        CarPhotos.remove(for: car)
        garage = Garage.join(list)
        if Garage.same(car, vehicle) { vehicle = list.first ?? "" }
        deleting = nil
    }
}
