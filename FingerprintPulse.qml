import QtQuick
import Caelestia.Config
import qs.components
import qs.services

// The pulsing fingerprint indicator shared by the polkit card and the standalone
// fingerprint window shown while a PAM stack (for example sudo) waits for a finger.
Item {
    id: root

    // Stop the animations when nothing is waiting, so the shell is idle.
    property bool active: true

    implicitHeight: 84

    Rectangle {
        anchors.centerIn: parent
        width: 60
        height: 60
        radius: width / 2
        color: "transparent"
        border.width: 1.5
        border.color: Colours.palette.m3primary
        opacity: 0

        SequentialAnimation on scale {
            running: root.active
            loops: Animation.Infinite
            NumberAnimation { from: 0.85; to: 1.5; duration: 1700; easing.type: Easing.OutCubic }
        }
        SequentialAnimation on opacity {
            running: root.active
            loops: Animation.Infinite
            NumberAnimation { from: 0.5; to: 0; duration: 1700; easing.type: Easing.OutCubic }
        }
    }

    MaterialIcon {
        anchors.centerIn: parent
        text: "fingerprint"
        color: Colours.palette.m3primary
        fontStyle: Tokens.font.icon.large

        SequentialAnimation on scale {
            running: root.active
            loops: Animation.Infinite
            NumberAnimation { from: 1; to: 1.08; duration: 850; easing.type: Easing.InOutSine }
            NumberAnimation { from: 1.08; to: 1; duration: 850; easing.type: Easing.InOutSine }
        }
    }
}
