import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

@main
final class Fixture: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions opts: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = FixtureScreen()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
final class FixtureScreen: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let image = UIButton(type: .system)
        image.setTitle("Share synthetic QR image", for: .normal)
        image.accessibilityIdentifier = "shareImage"
        image.addTarget(self, action: #selector(shareImage), for: .touchUpInside)
        let url = UIButton(type: .system)
        url.setTitle("Share synthetic URL", for: .normal)
        url.accessibilityIdentifier = "shareURL"
        url.addTarget(self, action: #selector(shareURL), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [image, url])
        stack.axis = .vertical
        stack.spacing = 32
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }
    @objc private func shareImage() {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("PAS-REAL-SHARE-IMAGE-QA".utf8)
        let ciImage = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let qr = CIContext().createCGImage(ciImage, from: ciImage.extent)!
        let image = UIGraphicsImageRenderer(size: CGSize(width: 700, height: 800)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 700, height: 800))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 42), .foregroundColor: UIColor.black]
            ("Synthetic image ticket" as NSString).draw(at: CGPoint(x: 40, y: 50), withAttributes: attrs)
            UIImage(cgImage: qr).draw(in: CGRect(x: 150, y: 180, width: 400, height: 400))
        }
        present(UIActivityViewController(activityItems: [image], applicationActivities: nil), animated: true)
    }
    @objc private func shareURL() {
        present(UIActivityViewController(activityItems: [URL(string: "https://example.invalid/PAS-REAL-SHARE-URL-QA")!], applicationActivities: nil), animated: true)
    }
}
