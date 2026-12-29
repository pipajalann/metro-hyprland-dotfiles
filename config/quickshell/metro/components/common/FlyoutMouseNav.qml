import QtQuick
import "../../services"

// Transparent top-level catcher for Mouse Back / Forward side buttons
// across Action Center and all right-edge flyouts without blocking clicks,
// hover, cursor shapes, text selection, or scroll wheels.
Item {
    anchors.fill: parent
    z: 998

    MouseArea {
        anchors.fill: parent
        hoverEnabled: false
        acceptedButtons: Qt.BackButton | Qt.ForwardButton
        onClicked: function(mouse) {
            if (mouse.button === Qt.BackButton) {
                ThemeState.flyoutGoBack();
            } else if (mouse.button === Qt.ForwardButton) {
                ThemeState.flyoutGoForward();
            }
        }
    }
}
