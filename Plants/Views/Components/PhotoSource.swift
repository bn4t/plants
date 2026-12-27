import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

enum PhotoSource {
    case camera
    case library

    @MainActor static var hasCamera: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }
}

extension View {
    /// Opens the camera or photo library when `source` is set, then hands back a resized JPEG.
    func photoSource(_ source: Binding<PhotoSource?>, onPick: @escaping (Data) -> Void) -> some View {
        modifier(PhotoSourceModifier(source: source, onPick: onPick))
    }
}

private struct PhotoSourceModifier: ViewModifier {
    @Environment(\.openURL) private var openURL
    @Binding var source: PhotoSource?
    let onPick: (Data) -> Void

    @State private var showingCamera = false
    @State private var showingLibrary = false
    @State private var showingCameraDenied = false
    @State private var captured: UIImage?
    @State private var selection: PhotosPickerItem?
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: source) {
                switch source {
                case .camera:
                    let denied = [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video))
                    if denied { showingCameraDenied = true } else { showingCamera = true }
                case .library: showingLibrary = true
                case nil: break
                }
                source = nil
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker(image: $captured).ignoresSafeArea()
            }
            .photosPicker(isPresented: $showingLibrary, selection: $selection, matching: .images)
            .onChange(of: captured) {
                guard let captured else { return }
                self.captured = nil
                pick(captured)
            }
            .task(id: selection) {
                guard let item = selection else { return }
                let data = try? await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled else { return }
                selection = nil
                pick(data.flatMap(UIImage.init(data:)))
            }
            .alert("Camera access is off", isPresented: $showingCameraDenied) {
                Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow camera access for Plants, or choose a photo from your library.")
            }
            .errorAlert("Couldn’t use that photo", message: $errorMessage)
    }

    private func pick(_ image: UIImage?) {
        if let data = image.flatMap(PhotoProcessor.process) {
            onPick(data)
        } else {
            errorMessage = "The photo could not be read. Try another one."
        }
    }
}
