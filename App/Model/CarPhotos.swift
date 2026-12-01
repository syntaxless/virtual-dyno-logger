import UIKit

/// One photo per car in the garage, so cars are easy to tell apart. Kept in Application Support (not in Documents, so
/// they don't show in the Files app next to the runs), named by the car's profile id. With garage sync on, it is also
/// the car's cover photo in the Dragon Drive account, and `time(for:)`, when it was set, says which copy is newer.
enum CarPhotos {
    private static let timesKey = "carPhotoAt"

    /// When the car's photo was set, in milliseconds since 1970 (Dragon Drive's `photoAt`), or nil with no photo.
    static func time(for car: String) -> Double? {
        guard image(for: car) != nil else { return nil }
        return (UserDefaults.standard.dictionary(forKey: timesKey)?[VehicleProfiles.id(car)] as? NSNumber)?.doubleValue ?? 1
    }

    private static func setTime(_ t: Double?, for car: String) {
        var m = UserDefaults.standard.dictionary(forKey: timesKey) ?? [:]
        if let t { m[VehicleProfiles.id(car)] = t } else { m.removeValue(forKey: VehicleProfiles.id(car)) }
        UserDefaults.standard.set(m, forKey: timesKey)
    }

    static func data(for car: String) -> Data? { try? Data(contentsOf: url(car)) }

    /// Keeps a photo that came from the account as it is, with the account's time.
    static func store(_ jpeg: Data, at time: Double, for car: String) {
        guard !VehicleProfiles.id(car).isEmpty, UIImage(data: jpeg) != nil else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if (try? jpeg.write(to: url(car), options: .atomic)) != nil { setTime(time, for: car) }
    }

    private static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("CarPhotos", isDirectory: true)
    }

    private static func url(_ car: String) -> URL { dir.appendingPathComponent(VehicleProfiles.id(car) + ".jpg") }

    static func image(for car: String) -> UIImage? {
        guard !VehicleProfiles.id(car).isEmpty else { return nil }
        return UIImage(contentsOfFile: url(car).path)
    }

    /// Saves the photo scaled down to 800 px on its long side, as a JPEG.
    static func save(_ image: UIImage, for car: String) {
        guard !VehicleProfiles.id(car).isEmpty else { return }
        let scale = min(1, 800 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.8) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: url(car), options: .atomic)
        setTime((Date().timeIntervalSince1970 * 1000).rounded(), for: car)
    }

    static func remove(for car: String) {
        try? FileManager.default.removeItem(at: url(car))
        setTime(nil, for: car)
    }
}
