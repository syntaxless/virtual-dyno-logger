import SwiftUI

/// The Profile tab, which replaced About: the garage (car presets) on top, settings in the middle, and what the About
/// tab showed at the bottom.
struct ProfileView: View {
    @EnvironmentObject private var recorder: Recorder
    @EnvironmentObject private var phoneGPS: PhoneGPS
    @AppStorage("vehicle") private var vehicle = ""
    @AppStorage(Garage.key) private var garage = ""
    @AppStorage("useGoPro") private var useGoPro = true
    @AppStorage("fetchWeather") private var fetchWeather = true
    @AppStorage("guideCoasts") private var guideCoasts = true
    @ObservedObject private var syncer = GarageSyncer.shared
    @State private var newCar = ""
    @State private var editing: Car?
    @State private var deleting: Car?
    @State private var profilesChanged = 0
    @FocusState private var typing: Bool

    private struct Car: Identifiable { let id: String }

    private var cars: [String] { Garage.cars(garage, current: vehicle) }

    var body: some View {
        NavigationStack {
            TerminalScreen(path: "logger/profile", status: "v" + AboutPanels.version) {
                garagePanel
                settingsPanel
                HandsFreePanel()
                DragonDrivePanel()
                AboutPanels()
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear { syncer.syncSoon(after: 0) }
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
                .id("\(profilesChanged)-\(syncer.revision)")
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
            GarageSyncer.shared.touched()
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
        GarageSyncer.shared.touched()
    }
}

/// Siri's phrases, and what they need: Location set to Always to start with the phone locked.
struct HandsFreePanel: View {
    @EnvironmentObject private var phoneGPS: PhoneGPS

    var body: some View {
        Panel(title: "Hands-free (Siri)") {
            (Text("Say ").foregroundColor(Phosphor.mut) + Text("\"Start dyno\"").foregroundColor(Phosphor.hi)
             + Text(" to start a run and ").foregroundColor(Phosphor.mut) + Text("\"End dyno\"").foregroundColor(Phosphor.hi)
             + Text(" to save it (or \"Start Dyno logging\" and \"Stop Dyno logging\"). Siri uses the devices from the Devices tab that are in range, and starts your GoPros.")
                .foregroundColor(Phosphor.mut))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(always ? "[ OK ]" : "[ -- ]").foregroundStyle(always ? Phosphor.fg : Phosphor.dim)
                Text(always ? "Location: Always. Siri can start runs with the phone locked."
                            : "Location: \(name). Siri opens the app to start a run.")
                    .foregroundStyle(Phosphor.mut)
            }
            if !always {
                Button("Allow Always") { phoneGPS.requestAlways() }.buttonStyle(BracketButtonStyle())
                Text("Only needed with the iPhone's own GPS: with a RaceBox or other Bluetooth GPS, Siri starts without it. "
                     + "Turn on Settings, Siri, Allow Siri When Locked as well.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }
        }
    }

    private var always: Bool { phoneGPS.authorization == .authorizedAlways }

    private var name: String {
        switch phoneGPS.authorization {
        case .authorizedWhenInUse: return "While Using"
        case .denied, .restricted: return "Off"
        default: return "Not set"
        }
    }
}

/// Optional Dragon Drive sign-in, so the Dyno tab can post a run's chart to the person's Dragon Drive feed. The logger
/// itself has no feed or followers.
struct DragonDrivePanel: View {
    @ObservedObject private var dd = DragonDrive.shared
    @ObservedObject private var store = AppServices.shared.sessions
    @ObservedObject private var toDD = RunDriveSync.shared
    @State private var confirmAddAll = false
    @ObservedObject private var syncer = GarageSyncer.shared
    @AppStorage(GarageSyncer.enabledKey) private var syncGarage = true
    @State private var email = ""
    @State private var code = ""
    @State private var sent = false
    @State private var usePassword = false
    @State private var password = ""
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false
    @FocusState private var field: Int?

    var body: some View {
        Panel(title: "Dragon Drive") {
            if let s = dd.session {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("[ OK ]").foregroundStyle(Phosphor.fg)
                    Text("Signed in as " + (s.handle.map { "@" + $0 } ?? s.email) + ".").foregroundStyle(Phosphor.mut)
                }
                Toggle("Sync my garage", isOn: $syncGarage).toggleStyle(BracketToggleStyle())
                    .onChange(of: syncGarage) { if syncGarage { syncer.syncSoon(after: 0) } }
                Text(syncGarage ? "Your cars, their details and photos stay the same here, in Dragon Drive and on the Virtual Dyno "
                                  + "website. Cars added here start private on your Dragon Drive profile."
                                : "Your garage stays on this iPhone.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
                if syncGarage, let st = syncer.status {
                    PromptLine(text: st, color: syncer.failed ? Phosphor.err : Phosphor.mut)
                }
                Text(s.handle == nil ? "To post a run's chart to the Dragon Drive feed, pick a @handle in Dragon Drive first."
                                     : "Post to Dragon Drive in the Dyno tab puts the shown chart in your Dragon Drive feed.")
                    .foregroundStyle(Phosphor.mut)
                // Runs recorded before signing in, or never sent: added only when the owner taps this, private in Dragon Drive.
                let unsent = RunDriveSync.unsent(store.sessions)
                if !unsent.isEmpty {
                    Button(toDD.busy ? "Adding..." : "Add \(unsent.count) run\(unsent.count == 1 ? "" : "s") to Dragon Drive") { confirmAddAll = true }
                        .buttonStyle(BracketButtonStyle())
                        .disabled(toDD.busy)
                        .confirmationDialog("Add \(unsent.count) run\(unsent.count == 1 ? "" : "s") to Dragon Drive?", isPresented: $confirmAddAll,
                                            titleVisibility: .visible) {
                            Button("Add as private drives") { Task { await toDD.add(unsent) } }
                        } message: {
                            Text("Each run's GPS route and its distance, speed and timed runs go to your Dragon Drive drives, "
                                 + "so they show on its Routes map. They stay private until you share one there. Engine logs stay on this iPhone.")
                        }
                    Text("Every run with GPS on this iPhone can show as a drive in Dragon Drive, including runs from before you signed in. "
                         + "Or add them one at a time from Runs.")
                        .font(.vtCaption).foregroundStyle(Phosphor.mut)
                }
                if let st = toDD.status { PromptLine(text: st, color: toDD.failed ? Phosphor.err : Phosphor.amber) }
                Button("Sign out") { dd.signOut(); syncer.signedOut(); sent = false; code = ""; password = ""; message = nil }
                    .buttonStyle(BracketButtonStyle())
            } else {
                Text("Optional. One account for Dyno Logger, Dragon Drive and the Virtual Dyno website: sign in to keep your "
                     + "garage the same in all three and to post a run's dyno chart to your Dragon Drive feed. Nothing is "
                     + "posted unless you tap Post.")
                    .foregroundStyle(Phosphor.mut)
                TextField("", text: $email, prompt: Text("Dragon Drive email").foregroundColor(Phosphor.mut))
                    .focused($field, equals: 0)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit(send)
                    .terminalField(focused: field == 0)
                if usePassword {
                    SecureField("", text: $password, prompt: Text("Password").foregroundColor(Phosphor.mut))
                        .focused($field, equals: 2)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit(signIn)
                        .terminalField(focused: field == 2)
                    Button(busy ? "Signing in..." : "Sign in", action: signIn)
                        .buttonStyle(BracketButtonStyle())
                        .disabled(busy || !email.contains("@") || password.isEmpty)
                } else if sent {
                    TextField("", text: $code, prompt: Text("Code from the email").foregroundColor(Phosphor.mut))
                        .focused($field, equals: 1)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .terminalField(focused: field == 1)
                }
                if !usePassword { HStack(spacing: 12) {
                    if sent {
                        Button(busy ? "Signing in..." : "Sign in", action: verify)
                            .buttonStyle(BracketButtonStyle())
                            .disabled(busy || code.filter(\.isNumber).count < 6)
                    }
                    Button(sent ? "Send again" : (busy ? "Sending..." : "Email me a code"), action: send)
                        .buttonStyle(BracketButtonStyle())
                        .disabled(busy || !email.contains("@"))
                } }
                Button(usePassword ? "Use an emailed code instead" : "Use a password instead") { usePassword.toggle(); message = nil }
                    .buttonStyle(BracketButtonStyle(color: Phosphor.mut))
                Text("No account? Enter your email and the code makes one. By making an account you agree to Dragon Drive's "
                     + "Terms and Privacy Policy at dragondrive.turboloser.co.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }
            if let message {
                PromptLine(text: message, color: failed ? Phosphor.err : Phosphor.fg)
            }
        }
        // Dragon Drive saves a whole account at once, so a run added while another device synced can be lost: send it again.
        .task(id: dd.signedIn) { await toDD.recheck() }
    }

    private func send() {
        let e = email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), !busy else { return }
        busy = true
        Task {
            do {
                try await dd.sendCode(to: e)
                sent = true
                failed = false
                message = "Code sent to \(e). It's in the Dragon Drive sign-in email."
                field = 1
            } catch {
                failed = true
                message = error.localizedDescription
            }
            busy = false
        }
    }

    private func signIn() {
        guard !busy else { return }
        busy = true
        Task {
            do {
                try await dd.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password)
                syncer.syncSoon(after: 0)
                failed = false
                message = nil
                password = ""
            } catch {
                failed = true
                message = error.localizedDescription
            }
            busy = false
        }
    }

    private func verify() {
        busy = true
        Task {
            do {
                try await dd.verify(email: email.trimmingCharacters(in: .whitespaces), code: code)
                syncer.syncSoon(after: 0)
                failed = false
                message = nil
                code = ""
                sent = false
            } catch {
                failed = true
                message = error.localizedDescription
            }
            busy = false
        }
    }
}
