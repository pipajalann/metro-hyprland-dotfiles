import QtQuick
import "../../services"

// Transparent top-level catcher for Mouse Back / Forward side buttons
// across Action Center and all right-edge flyouts without blocking clicks,
// hover, cursor shapes, text selection, or scroll wheels.
Item {
    anchors.fill: parent
    z: 998

    TapHandler {
        acceptedDevices: PointerDevice.Mouse
        acceptedPointerTypes: PointerDevice.Generic
        acceptedButtons: Qt.BackButton | Qt.ForwardButton
        gesturePolicy: TapHandler.ReleaseWithinBounds
        dragThreshold: 24
        onTapped: function(eventPoint, button) {
            if (button === Qt.BackButton) {
                ThemeState.flyoutGoBack();
            } else if (button === Qt.ForwardButton) {
                ThemeState.flyoutGoForward();
            }
        }
    }
}
