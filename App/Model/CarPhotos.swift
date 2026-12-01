import UIKit

/// One photo per car in the garage, so cars are easy to tell apart. Kept on the phone only, in Application Support
/// (not in Documents, so they don't show in the Files app next to the runs), named by the car's profile id.
enum CarPhotos {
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
    }

    static func remove(for car: String) {
        try? FileManager.default.removeItem(at: url(car))
    }
}
