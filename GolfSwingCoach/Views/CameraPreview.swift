import AVFoundation
import SwiftUI

/// Live camera feed, aspect-filled, portrait. The front camera is shown as a
/// mirror (the frames used for tracking and recording are not mirrored).
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    /// Passed in so the view refreshes (and rotates) once the session starts.
    var isRunning = false
    /// Passed in so the rotation is applied again after switching cameras.
    var position: AVCaptureDevice.Position = .back

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.applyRotation()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        func applyRotation() {
            // The connection exists only once the session has inputs.
            if let connection = previewLayer.connection,
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            applyRotation()
        }
    }
}
