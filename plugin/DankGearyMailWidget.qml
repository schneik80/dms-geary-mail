import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Modules.Plugins
import qs.DCommon.Widgets

PluginComponent {
    id: root

    // ---- settings (see DankGearyMailSettings.qml) ----
    property int refreshInterval: parseInt(pluginData.refreshInterval) || 2
    property string countMode: pluginData.countMode || "inbox"
    property bool hideWhenZero: pluginData.hideWhenZero ?? false
    property bool showPerAccount: pluginData.showPerAccount ?? false
    property string clickAction: pluginData.clickAction || "popout"
    property string launchCommand: pluginData.launchCommand || detectedLaunchCommand

    // ---- state ----
    property var accounts: []
    property int total: 0
    property bool gearyRunning: false
    property string detectedLaunchCommand: "flatpak run org.gnome.Geary"
    property string lastError: ""
    property string lastUpdated: ""
    property bool loading: false
    property string scriptPath: Qt.resolvedUrl("geary-unread.py").toString().replace("file://", "")

    // Theme.accent() slots by account position, ordered so neighbours stay distinct for colour-blind users
    readonly property var accentOrder: ["teal", "orange", "purple", "green", "pink", "yellow", "blue", "red"]
    readonly property var unreadShares: computeShares(accounts)
    readonly property bool hidden: hideWhenZero && total === 0 && lastError === ""

    popoutWidth: 380

    pillClickAction: clickAction === "launch" ? function () { root.openGeary() } : null
    pillRightClickAction: function () { root.openGeary() }

    onPluginServiceChanged: if (pluginService) refresh()
    onCountModeChanged: refresh()
    onHiddenChanged: applyVisibility()
    Component.onCompleted: {
        applyVisibility()
        refresh()
    }

    Timer {
        interval: Math.max(1, root.refreshInterval) * 60000
        repeat: true
        running: true
        onTriggered: root.refresh()
    }

    function applyVisibility() {
        if (hidden) setVisibilityOverride(false)
        else clearVisibilityOverride()
    }

    function openGeary() {
        Quickshell.execDetached(["sh", "-c", root.launchCommand])
    }

    function refresh() {
        if (loading) return
        loading = true
        fetchProcessComponent.createObject(root)
    }

    function statusText() {
        if (lastError !== "") return "!"
        if (showPerAccount && accounts.length > 1)
            return accounts.map(a => a.unread === null ? "?" : a.unread).join("·")
        return String(total)
    }

    function statusIcon() {
        if (lastError !== "") return "mail_lock"
        return total > 0 ? "mark_email_unread" : "mail"
    }

    function statusColor() {
        if (lastError !== "") return Theme.error
        if (!gearyRunning) return Theme.warning
        return Theme.widgetIconColor
    }

    // Accounts with unread mail as whole percentages that add up to 100
    // (largest remainder). Accounts past the last accent colour share "Other".
    function computeShares(list) {
        const parts = []
        list.forEach((a, i) => {
            const unread = a.unread || 0
            if (unread <= 0) return
            if (i < accentOrder.length) {
                parts.push({ name: a.name, unread: unread, accent: accentOrder[i] })
                return
            }
            const last = parts[parts.length - 1]
            if (last && last.accent === "") last.unread += unread
            else parts.push({ name: "Other", unread: unread, accent: "" })
        })
        const sum = parts.reduce((n, p) => n + p.unread, 0)
        parts.forEach(p => {
            p.fraction = p.unread / sum
            p.percent = Math.floor(p.fraction * 100)
        })
        const left = 100 - parts.reduce((n, p) => n + p.percent, 0)
        parts.slice()
            .sort((a, b) => (b.fraction * 100 - b.percent) - (a.fraction * 100 - a.percent))
            .slice(0, left)
            .forEach(p => p.percent += 1)
        return parts
    }

    function shareColor(accent) {
        const pair = Theme.accent(accent)
        if (!pair) return Theme.outline
        return Theme.isLightMode ? pair.onContainer : pair.container
    }

    function shareLabel(share) {
        return share.percent === 0 ? "<1%" : share.percent + "%"
    }

    function formatTime(ts) {
        if (!ts) return ""
        const d = new Date(ts * 1000)
        const now = new Date()
        if (d.toDateString() === now.toDateString())
            return Qt.formatTime(d, "HH:mm")
        return Qt.formatDate(d, "MMM d")
    }

    property Component fetchProcessComponent: Component {
        Process {
            id: fetchProcess
            running: true
            command: ["python3", root.scriptPath, "--mode", root.countMode, "--recent", "5"]

            stdout: StdioCollector {
                onStreamFinished: {
                    try {
                        const data = JSON.parse(text)
                        root.accounts = data.accounts || []
                        root.total = data.total || 0
                        root.gearyRunning = !!data.gearyRunning
                        if (data.launchCommand) root.detectedLaunchCommand = data.launchCommand
                        root.lastError = data.error || ""
                        root.lastUpdated = Qt.formatTime(new Date(), "HH:mm")
                    } catch (e) {
                        root.lastError = "bad output from geary-unread.py"
                        console.error("[DankGearyMail] parse failed:", e, text)
                    }
                    root.loading = false
                    fetchProcess.destroy()
                }
            }
            onExited: exitCode => {
                if (exitCode !== 0) {
                    console.warn("[DankGearyMail] geary-unread.py exited", exitCode)
                    root.loading = false
                }
            }
        }
    }

    // ---- bar pills ----
    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingXS

            DIcon {
                name: root.statusIcon()
                size: root.iconSize
                color: root.statusColor()
                anchors.verticalCenter: parent.verticalCenter
            }

            StyledText {
                text: root.statusText()
                font.pixelSize: root.textSize
                font.weight: Font.Medium
                color: Theme.widgetTextColor
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS

            DIcon {
                name: root.statusIcon()
                size: root.iconSize
                color: root.statusColor()
                anchors.horizontalCenter: parent.horizontalCenter
            }

            StyledText {
                text: root.showPerAccount ? String(root.total) : root.statusText()
                font.pixelSize: root.textSize
                font.weight: Font.Medium
                color: Theme.widgetTextColor
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    // ---- popout ----
    popoutContent: Component {
        PopoutComponent {
            id: popout

            headerText: "Mail"
            detailsText: {
                if (root.lastError !== "") return root.lastError
                if (!root.gearyRunning) return "Geary not running — counts may be stale"
                return root.total + " unread • updated " + root.lastUpdated
            }

            Component.onCompleted: root.refresh()

            Column {
                width: parent.width
                spacing: Theme.spacingS

                Repeater {
                    model: root.accounts

                    delegate: StyledRect {
                        id: accountRow
                        required property var modelData
                        property bool expanded: false

                        width: parent.width
                        height: accountColumn.implicitHeight + Theme.spacingM * 2
                        radius: Theme.cornerRadius
                        color: Theme.foregroundColor(accountArea.containsMouse ? Theme.chipSurface : Theme.cardSurface)

                        MouseArea {
                            id: accountArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: accountRow.expanded = !accountRow.expanded
                        }

                        Column {
                            id: accountColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: Theme.spacingM
                            spacing: Theme.spacingS

                            Row {
                                width: parent.width
                                spacing: Theme.spacingS

                                DIcon {
                                    name: accountRow.modelData.error ? "error" : "account_circle"
                                    size: Theme.iconSize - 4
                                    color: accountRow.modelData.error ? Theme.error : Theme.surfaceVariantText
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                StyledText {
                                    width: parent.width - Theme.iconSize - badge.width - Theme.spacingS * 2
                                    text: accountRow.modelData.name
                                    elide: Text.ElideMiddle
                                    font.pixelSize: Theme.fontSizeMedium
                                    color: Theme.surfaceText
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Rectangle {
                                    id: badge
                                    width: Math.max(Math.round(height * 1.25), badgeText.implicitWidth + Theme.spacingM)
                                    height: Math.round(Theme.fontSizeSmall * 1.8)
                                    radius: height / 2
                                    color: (accountRow.modelData.unread || 0) > 0 ? Theme.primary : Theme.surfaceVariant
                                    anchors.verticalCenter: parent.verticalCenter

                                    StyledText {
                                        id: badgeText
                                        anchors.centerIn: parent
                                        text: accountRow.modelData.unread === null ? "?" : String(accountRow.modelData.unread)
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.weight: Font.Bold
                                        color: (accountRow.modelData.unread || 0) > 0 ? Theme.primaryText : Theme.surfaceVariantText
                                    }
                                }
                            }

                            StyledText {
                                visible: !!accountRow.modelData.error
                                width: parent.width
                                text: accountRow.modelData.error || ""
                                wrapMode: Text.WordWrap
                                font.pixelSize: Theme.fontSizeSmall
                                color: Theme.error
                            }

                            Column {
                                visible: accountRow.expanded && (accountRow.modelData.recent || []).length > 0
                                width: parent.width
                                spacing: Theme.spacingXS

                                Repeater {
                                    model: accountRow.modelData.recent || []

                                    delegate: Row {
                                        required property var modelData
                                        width: parent.width
                                        spacing: Theme.spacingS

                                        Column {
                                            width: parent.width - timeText.width - Theme.spacingS
                                            StyledText {
                                                width: parent.width
                                                text: modelData.from || "(unknown)"
                                                elide: Text.ElideRight
                                                font.pixelSize: Theme.fontSizeSmall
                                                font.weight: Font.Medium
                                                color: Theme.surfaceText
                                            }
                                            StyledText {
                                                width: parent.width
                                                text: modelData.subject
                                                elide: Text.ElideRight
                                                font.pixelSize: Theme.fontSizeSmall
                                                color: Theme.surfaceVariantText
                                            }
                                        }

                                        StyledText {
                                            id: timeText
                                            text: root.formatTime(modelData.ts)
                                            font.pixelSize: Theme.fontSizeSmall
                                            color: Theme.surfaceVariantText
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                StyledText {
                    visible: root.accounts.length === 0
                    width: parent.width
                    text: root.loading ? "Loading…" : "No Geary accounts found"
                    horizontalAlignment: Text.AlignHCenter
                    font.pixelSize: Theme.fontSizeMedium
                    color: Theme.surfaceVariantText
                }

                StyledRect {
                    visible: root.accounts.length > 1 && root.unreadShares.length > 0
                    width: parent.width
                    height: shareColumn.implicitHeight + Theme.spacingM * 2
                    radius: Theme.cornerRadius
                    color: Theme.foregroundColor(Theme.cardSurface)

                    Column {
                        id: shareColumn
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: Theme.spacingM
                        spacing: Theme.spacingS

                        StyledText {
                            text: "Share of unread"
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Theme.fontWeightMedium
                            color: Theme.surfaceVariantText
                        }

                        Row {
                            id: shareBar
                            // every segment gets this much, so tiny shares stay visible
                            readonly property real minSegment: Theme.spacingXS
                            readonly property real scalable: width - spacing * (root.unreadShares.length - 1) - minSegment * root.unreadShares.length

                            width: parent.width
                            height: Theme.spacingS
                            spacing: Theme.spacingXXS
                            Accessible.role: Accessible.Graphic
                            Accessible.name: "Share of unread: " + root.unreadShares.map(s => s.name + " " + root.shareLabel(s)).join(", ")

                            Repeater {
                                model: root.unreadShares

                                delegate: Rectangle {
                                    required property var modelData
                                    required property int index
                                    readonly property real endRadius: Theme.fullRadius(width, height)

                                    width: shareBar.minSegment + shareBar.scalable * modelData.fraction
                                    height: shareBar.height
                                    color: root.shareColor(modelData.accent)
                                    topLeftRadius: index === 0 ? endRadius : 0
                                    bottomLeftRadius: topLeftRadius
                                    topRightRadius: index === root.unreadShares.length - 1 ? endRadius : 0
                                    bottomRightRadius: topRightRadius
                                }
                            }
                        }

                        Column {
                            width: parent.width
                            spacing: Theme.spacingXS

                            Repeater {
                                model: root.unreadShares

                                delegate: Row {
                                    id: shareRow
                                    required property var modelData
                                    width: parent.width
                                    spacing: Theme.spacingS

                                    Rectangle {
                                        id: shareDot
                                        width: Theme.spacingS
                                        height: width
                                        radius: Theme.fullRadius(width, height)
                                        color: root.shareColor(shareRow.modelData.accent)
                                        anchors.verticalCenter: parent.verticalCenter
                                    }

                                    StyledText {
                                        width: parent.width - shareDot.width - sharePercent.width - Theme.spacingS * 2
                                        text: shareRow.modelData.name
                                        wrapMode: Text.NoWrap
                                        elide: Text.ElideMiddle
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: Theme.surfaceText
                                    }

                                    StyledText {
                                        id: sharePercent
                                        text: root.shareLabel(shareRow.modelData)
                                        font.pixelSize: Theme.fontSizeSmall
                                        font.weight: Theme.fontWeightMedium
                                        color: Theme.surfaceText
                                    }
                                }
                            }
                        }
                    }
                }

                Row {
                    width: parent.width
                    spacing: Theme.spacingS
                    layoutDirection: Qt.RightToLeft

                    DButton {
                        text: "Open Geary"
                        iconName: "open_in_new"
                        onClicked: {
                            root.openGeary()
                            popout.closePopout && popout.closePopout()
                        }
                    }

                    DActionButton {
                        iconName: "refresh"
                        tooltipText: "Refresh"
                        anchors.verticalCenter: parent.verticalCenter
                        onClicked: root.refresh()
                    }
                }
            }
        }
    }
}
