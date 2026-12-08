import ARKit
import SceneKit
import SwiftUI
import UIKit

/// Full-screen front camera feed that streams face blendshapes to the view model.
struct FaceTrackingView: UIViewRepresentable {
    let viewModel: GameViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.automaticallyUpdatesLighting = true
        view.session.delegate = context.coordinator
        view.session.delegateQueue = .main
        Coordinator.run(view.session)
        viewModel.snapshotProvider = { [weak view] in view?.snapshot() }
        UIApplication.shared.isIdleTimerDisabled = true
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}

    static func dismantleUIView(_ uiView: ARSCNView, coordinator: Coordinator) {
        uiView.session.pause()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    final class Coordinator: NSObject, ARSessionDelegate {
        private let viewModel: GameViewModel

        init(viewModel: GameViewModel) {
            self.viewModel = viewModel
        }

        static func run(_ session: ARSession) {
            guard ARFaceTrackingConfiguration.isSupported else { return }
            let configuration = ARFaceTrackingConfiguration()
            configuration.maximumNumberOfTrackedFaces = 1
            session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        }

        // All callbacks arrive on the main queue (see delegateQueue above).

        func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
            guard let face = anchors.compactMap({ $0 as? ARFaceAnchor }).first else { return }
            let reading = FaceReading(anchor: face)
            let model = viewModel
            MainActor.assumeIsolated { model.receive(reading) }
        }

        func sessionWasInterrupted(_ session: ARSession) {
            let model = viewModel
            MainActor.assumeIsolated { model.sessionFailed("Camera interrupted.") }
        }

        func sessionInterruptionEnded(_ session: ARSession) {
            Coordinator.run(session)
        }

        func session(_ session: ARSession, didFailWithError error: Error) {
            let message = error.localizedDescription
            let model = viewModel
            MainActor.assumeIsolated { model.sessionFailed(message) }
            // Retry once the system has had a moment to release the camera.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak session] in
                guard let session else { return }
                Coordinator.run(session)
            }
        }
    }
}

extension FaceReading {
    init(anchor: ARFaceAnchor) {
        func value(_ location: ARFaceAnchor.BlendShapeLocation) -> Float {
            anchor.blendShapes[location]?.floatValue ?? 0
        }
        self.init(
            smileLeft: value(.mouthSmileLeft),
            smileRight: value(.mouthSmileRight),
            browInnerUp: value(.browInnerUp),
            jawOpen: value(.jawOpen),
            cheekPuff: value(.cheekPuff),
            isTracked: anchor.isTracked
        )
    }
}
