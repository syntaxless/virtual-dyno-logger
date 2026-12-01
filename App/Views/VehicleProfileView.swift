import DynoLoggerCore
import PhotosUI
import SwiftUI

/// One car in the garage: a photo, and every per-car field the Virtual Dyno has (its Car & Conditions fields that belong
/// to the car rather than the day). Weight and drag are written into every run's log; the rest go to the Dyno tab with
/// each run. The dyno uses them only where nothing measured the value.
struct VehicleProfileView: View {
    let vehicle: String
    @Environment(\.dismiss) private var dismiss
    @State private var curb = ""
    @State private var load = ""
    @State private var tank = ""
    @State private var cd = ""
    @State private var area = ""
    @State private var crr = ""
    @State private var loss = ""
    @State private var throttle = ""
    @State private var rpmpm = ""
    @State private var tire = ""
    @State private var photo: UIImage?
    @State private var photoChanged = false
    @State private var picked: PhotosPickerItem?
    @FocusState private var focus: Field?

    private enum Field { case curb, load, tank, cd, area, crr, loss, throttle, rpmpm, tire }

    var body: some View {
        TerminalScreen(path: "logger/garage", command: "edit \(vehicle.isEmpty ? "car" : vehicle)") {
            Panel(title: "Photo") {
                if let photo {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 180)
                        .clipped()
                        .overlay(Rectangle().stroke(Phosphor.dim, lineWidth: 1))
                        .accessibilityLabel("Photo of \(vehicle)")
                }
                HStack(spacing: 12) {
                    PhotosPicker(selection: $picked, matching: .images) { Text(photo == nil ? "Add a photo" : "Change photo") }
                        .buttonStyle(BracketButtonStyle())
                    if photo != nil {
                        Button("Remove") { photo = nil; photoChanged = true }.buttonStyle(BracketButtonStyle())
                    }
                }
                Text("Stays on this iPhone. It's only there to tell your cars apart.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }
            Panel(title: "Weight") {
                field("Curb weight (lb), with a full tank", $curb, .curb, "e.g. 3,300")
                field("Driver, passengers and cargo (lb)", $load, .load, "e.g. 200")
                field("Fuel tank (US gal)", $tank, .tank, "e.g. 14.5")
                Text("The car's fuel level takes off the fuel that is not in the tank, about 6.1 lb a gallon. "
                     + "Weight matters most: the dyno's drag and rolling resistance from a coast are only as good as it is.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }
            Panel(title: "Drag and rolling (optional)") {
                field("Drag coefficient (Cd)", $cd, .cd, "e.g. 0.32")
                field("Frontal area (m²)", $area, .area, "e.g. 2.2")
                field("Rolling resistance (Crr)", $crr, .crr, "e.g. 0.012")
                Text("Leave these empty to let the dyno use its defaults or measure them from two coasts.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }
            Panel(title: "Drivetrain (optional)") {
                field("Drivetrain loss (%)", $loss, .loss, "e.g. 20")
                field("Throttle position for a pull (%)", $throttle, .throttle, "e.g. 90")
                field("RPM per MPH in your pull gear", $rpmpm, .rpmpm, "e.g. 67")
                text("Wheel and tire size", $tire, .tire, "e.g. 245/40R18")
                Text("RPM per MPH is only needed for GPS-only runs, with no OBD-II. Tire size is for your reference for now.")
                    .font(.vtCaption).foregroundStyle(Phosphor.mut)
            }
            HStack(spacing: 12) {
                Button("Save") { save(); dismiss() }.buttonStyle(BracketButtonStyle())
                Button("Cancel") { dismiss() }.buttonStyle(BracketButtonStyle())
            }
        }
        .onAppear(perform: loadProfile)
        .onChange(of: picked) {
            guard let item = picked else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    photo = image
                    photoChanged = true
                }
                picked = nil
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>, _ f: Field, _ prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.vtSmall).foregroundStyle(Phosphor.hi)
            TextField("", text: text, prompt: Text(prompt).foregroundColor(Phosphor.mut))
                .keyboardType(.decimalPad)
                .focused($focus, equals: f)
                .terminalField(focused: focus == f)
        }
    }

    private func text(_ title: String, _ text: Binding<String>, _ f: Field, _ prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.vtSmall).foregroundStyle(Phosphor.hi)
            TextField("", text: text, prompt: Text(prompt).foregroundColor(Phosphor.mut))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused($focus, equals: f)
                .terminalField(focused: focus == f)
        }
    }

    private func num(_ s: String) -> Double? {
        let t = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "")
        return t.isEmpty ? nil : Double(t)
    }

    private func show(_ x: Double?) -> String {
        x.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }

    private func loadProfile() {
        let p = VehicleProfiles.profile(for: vehicle) ?? VehicleProfile()
        curb = show(p.curbWeightLb); load = show(p.driverCargoLb); tank = show(p.tankGallons)
        cd = show(p.dragCoefficient); area = show(p.frontalAreaM2); crr = show(p.rollingResistance)
        loss = show(p.drivetrainLossPercent); throttle = show(p.throttlePercent); rpmpm = show(p.rpmPerMPH)
        tire = p.tireSize ?? ""
        photo = CarPhotos.image(for: vehicle)
    }

    private func save() {
        VehicleProfiles.save(VehicleProfile(curbWeightLb: num(curb), driverCargoLb: num(load), tankGallons: num(tank),
                                            dragCoefficient: num(cd), frontalAreaM2: num(area), rollingResistance: num(crr),
                                            drivetrainLossPercent: num(loss), throttlePercent: num(throttle), rpmPerMPH: num(rpmpm),
                                            tireSize: tire).sanitized(), for: vehicle)
        if photoChanged {
            if let photo { CarPhotos.save(photo, for: vehicle) } else { CarPhotos.remove(for: vehicle) }
        }
    }
}
