#if SKIP
import SwiftUI

/// M14: A/B/C 최소 지도의 Android 진입점. 세 구현은 같은 인자를 받는다.
struct MiniMapView: View {
    // MARK: - Properties
    let variant: MiniMapVariant
    let initialCamera: MapCamera
    let markers: [MapMarker]
    let cameraCommand: MapCameraCommand?
    let onMarkerTap: (String) -> Void
    let onCameraIdle: (MapCamera) -> Void

    // MARK: - View
    var body: some View {
        ComposeView { context in
            switch self.variant {
            case .a:
                MiniNaverMapA(modifier: context.modifier, initialCamera: self.initialCamera, markers: self.markers, cameraCommand: self.cameraCommand, onMarkerTap: self.onMarkerTap, onCameraIdle: self.onCameraIdle)
            case .b:
                MiniNaverMapB(modifier: context.modifier, initialCamera: self.initialCamera, markers: self.markers, cameraCommand: self.cameraCommand, onMarkerTap: self.onMarkerTap, onCameraIdle: self.onCameraIdle)
            case .c:
                MiniNaverMapC(modifier: context.modifier, initialCamera: self.initialCamera, markers: self.markers, cameraCommand: self.cameraCommand, onMarkerTap: self.onMarkerTap, onCameraIdle: self.onCameraIdle)
            }
        }
    }
}
#endif
