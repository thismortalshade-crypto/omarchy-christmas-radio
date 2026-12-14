import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Christmas Radio: a Santa hat icon in the bar. Clicking opens a holiday-themed
// player featuring a large colorized wreath with a musical note in the center
// and a stylized "Stations" bow that opens a searchable list of curated and
// live Radio Browser Christmas streams.
Panel {
  id: root
  moduleName: "io.github.thismortalshade-crypto.christmas-radio"
  ipcTarget: "io.github.thismortalshade-crypto.christmas-radio"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---- Appearance & holiday palette (harmonizes with current Omarchy theme)
  readonly property bool vertical: bar ? bar.vertical : false
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property color popupText: Commons.Color.popups.text
  readonly property color popupDim: Qt.darker(popupText, 1.45)
  readonly property color holidayRed: "#c82333"
  readonly property color holidayRedBright: "#e33b4b"
  readonly property color holidayGreen: "#2b8a4e"
  readonly property color holidayGreenBright: "#3eb368"
  readonly property color holidayGold: "#f0be46"
  readonly property color holidayCardBg: Qt.rgba(0.11, 0.25, 0.16, 0.30)
  readonly property color holidayCardBorder: Qt.rgba(0.94, 0.75, 0.27, 0.34)

  readonly property string runtimeDir: {
    const dir = Quickshell.env("XDG_RUNTIME_DIR")
    return dir && dir.length > 0 ? dir : (Quickshell.env("HOME") + "/.cache")
  }
  readonly property string bridgeScriptPath: decodeURIComponent(Qt.resolvedUrl("stream_bridge.py").toString().replace(/^file:\/\//, ""))
  // Single per-instance socket path reused across station switches & removed on exit.
  readonly property string ipcSocket: runtimeDir + "/omarchy-xmas-radio-" + instanceToken + ".sock"
  property string instanceToken: String(Date.now()) + "-" + String(Math.floor(Math.random() * 100000))

  // ---- Navigation & search state
  // "player" | "stations"
  property string viewMode: "player"
  property string searchQuery: ""
  property int selectedStationIndex: 0
  property var remoteStations: []
  property bool remoteLoaded: false
  property bool remoteLoading: false
  property bool remoteError: false
  property string lastRemoteQuery: "__unloaded__"

  readonly property var visibleStations: Model.mergeStations(Model.CURATED_STATIONS, root.remoteStations, root.searchQuery)

  // ---- Playback & auto-retry state
  // "idle" | "connecting" | "retrying" | "playing" | "paused" | "error"
  property string playbackStatus: "idle"
  property var currentStation: Model.CURATED_STATIONS[0]
  property var pendingStation: null
  property bool userStopping: false
  property string trackTitle: ""
  property int retryAttempt: 0
  readonly property int maxRetries: 3
  property real volume: {
    const saved = Number(setting("volume", 75))
    return isFinite(saved) && saved >= 0 && saved <= 100 ? Math.round(saved) : 75
  }
  property bool muted: false

  readonly property bool isPlaying: playbackStatus === "playing"
  readonly property bool isPaused: playbackStatus === "paused"
  readonly property bool isConnecting: playbackStatus === "connecting" || playbackStatus === "retrying"
  readonly property bool isActive: isPlaying || isPaused || isConnecting

  readonly property string barTooltip: {
    if (root.opened) return ""
    const label = root.trackTitle !== ""
      ? Model.neutralizeMarkup(root.trackTitle, 64)
      : (root.currentStation ? Model.neutralizeMarkup(root.currentStation.name, 64) : "")
    if (root.isPlaying && label !== "") return strings.t("tooltipPlaying").arg(label)
    if (root.isPaused && label !== "") return strings.t("tooltipPaused").arg(label)
    return strings.t("tooltipIdle")
  }

  readonly property string statusLabel: {
    if (playbackStatus === "playing") return strings.t("statusPlaying")
    if (playbackStatus === "paused") return strings.t("statusPaused")
    if (playbackStatus === "connecting") return strings.t("statusConnecting")
    if (playbackStatus === "retrying") {
      return strings.t("statusRetrying")
        .arg(Commons.I18n.formatNumber(root.retryAttempt))
        .arg(Commons.I18n.formatNumber(root.maxRetries))
    }
    if (playbackStatus === "error") return strings.t("statusError")
    return strings.t("statusReady")
  }

  readonly property color statusColor: {
    if (playbackStatus === "playing") return holidayGreenBright
    if (playbackStatus === "paused") return holidayGold
    if (playbackStatus === "connecting" || playbackStatus === "retrying") return holidayGold
    if (playbackStatus === "error") return holidayRedBright
    return popupDim
  }

  // ---- Navigation helpers
  function openStations() {
    viewMode = "stations"
    selectedStationIndex = 0
    if (!remoteLoaded && !remoteLoading) fetchRemoteStations(searchQuery)
    Qt.callLater(function() {
      if (panel.loadedContent && panel.loadedContent.focusSearch)
        panel.loadedContent.focusSearch()
    })
  }

  function openPlayer() {
    viewMode = "player"
    Qt.callLater(function() {
      if (panel.loadedContent) panel.loadedContent.forceActiveFocus()
    })
  }

  function onSearchTextChanged(text) {
    searchQuery = text
    selectedStationIndex = 0
    searchDebounce.restart()
  }

  // ---- Radio Browser HTTPS search (explicit, bounded, no shell interpolation)
  function fetchRemoteStations(query) {
    const clean = Model.sanitizeText(query || "", 48)
    lastRemoteQuery = clean
    remoteLoading = true
    remoteError = false
    if (radioSearchProc.running) radioSearchProc.running = false
    radioSearchProc.command = [
      "curl", "-sS", "-L",
      "--max-time", "8",
      "--max-filesize", "524288",
      "-H", "User-Agent: OmarchyChristmasRadio/1.0",
      Model.radioBrowserUrl(clean)
    ]
    radioSearchProc.running = true
  }

  // ---- Playback engine (public-IP-enforced stream_bridge.py + mpv IPC)
  function launchBridge(station) {
    if (!station || !Model.isSafeStreamUrl(station.url)) {
      playbackStatus = "error"
      return
    }
    userStopping = false
    mpvProc.command = [
      "python3",
      root.bridgeScriptPath,
      station.url,
      root.ipcSocket,
      String(Math.round(root.volume)),
      root.muted ? "yes" : "no"
    ]
    mpvProc.running = true
  }

  function playStation(station) {
    if (!station || !Model.isSafeStreamUrl(station.url)) {
      playbackStatus = "error"
      return
    }
    retryTimer.stop()
    retryAttempt = 0
    currentStation = station
    trackTitle = ""
    playbackStatus = "connecting"

    if (mpvProc.running) {
      // Queue cleanly until the previous bridge exits so stale exit events never clobber state.
      pendingStation = station
      userStopping = true
      mpvProc.running = false
    } else {
      pendingStation = null
      launchBridge(station)
    }
  }

  function stopPlayback() {
    retryTimer.stop()
    retryAttempt = 0
    pendingStation = null
    userStopping = true
    playbackStatus = "idle"
    trackTitle = ""
    if (mpvProc.running) {
      mpvProc.running = false
    } else {
      cleanupProc.running = true
    }
  }

  function handleBridgeLine(rawLine) {
    const line = String(rawLine || "").trim()
    if (line === "") return
    if (userStopping || pendingStation !== null) return

    if (line === "STATUS:PLAYING") {
      retryAttempt = 0
      if (playbackStatus !== "paused") playbackStatus = "playing"
    } else if (line.indexOf("TITLE:") === 0) {
      const title = Model.sanitizeText(line.slice(6), 96)
      if (title !== "") {
        trackTitle = title
        retryAttempt = 0
        if (playbackStatus !== "paused") playbackStatus = "playing"
      }
    }
  }

  function togglePlayPause() {
    if (isPlaying) {
      sendIpcCommand(["set_property", "pause", true])
      playbackStatus = "paused"
    } else if (isPaused) {
      if (mpvProc.running) {
        sendIpcCommand(["set_property", "pause", false])
        playbackStatus = "playing"
      } else {
        // Reconnect seamlessly if the remote stream timed out during a long pause.
        playStation(currentStation || Model.CURATED_STATIONS[0])
      }
    } else if (isConnecting) {
      stopPlayback()
    } else {
      playStation(currentStation || Model.CURATED_STATIONS[0])
    }
  }

  function activateStationRow(station) {
    if (!station) return
    const isSame = currentStation && currentStation.url === station.url
    if (isSame && isActive) {
      togglePlayPause()
    } else {
      playStation(station)
    }
  }

  function stepStation(delta) {
    const list = visibleStations.length > 0 ? visibleStations : Model.CURATED_STATIONS
    if (list.length === 0) return
    let idx = -1
    if (currentStation) {
      for (let i = 0; i < list.length; i++) {
        if (list[i].url === currentStation.url) { idx = i; break }
      }
    }
    const nextIdx = idx < 0 ? 0 : (idx + delta + list.length) % list.length
    playStation(list[nextIdx])
  }

  function setVolumeLevel(val) {
    const clamped = Math.max(0, Math.min(100, Math.round(val)))
    volume = clamped
    if (clamped > 0 && muted) {
      muted = false
      if (isActive) sendIpcCommand(["set_property", "mute", false])
    }
    if (isActive) sendIpcCommand(["set_property", "volume", clamped])
  }

  function toggleMute() {
    muted = !muted
    if (isActive) sendIpcCommand(["set_property", "mute", muted])
  }

  function sendIpcCommand(cmdArray) {
    if (!ipcSocket || !mpvProc.running) return
    const payload = JSON.stringify({ command: cmdArray })
    const pyCode = "import socket,sys; s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM); s.settimeout(0.6); s.connect(sys.argv[1]); s.sendall((sys.argv[2]+'\\n').encode()); s.recv(1024); s.close()"
    if (ipcProc.running) ipcProc.running = false
    ipcProc.command = ["python3", "-c", pyCode, ipcSocket, payload]
    ipcProc.running = true
  }

  Component.onDestruction: {
    retryTimer.stop()
    pendingStation = null
    userStopping = true
    if (mpvProc.running) mpvProc.running = false
    cleanupProc.running = true
  }

  // ---- Background processes & on-demand timers (none run while idle!)
  Process {
    id: mpvProc
    stdout: SplitParser {
      onRead: function(line) { root.handleBridgeLine(line) }
    }
    onExited: function(exitCode) {
      if (root.pendingStation !== null) {
        const next = root.pendingStation
        root.pendingStation = null
        root.launchBridge(next)
        return
      }
      if (root.userStopping) {
        root.userStopping = false
        return
      }
      if (root.playbackStatus === "paused" || root.playbackStatus === "idle") {
        return
      }
      // Unexpected drop while playing or connecting: auto-retry up to maxRetries times.
      if (root.currentStation && root.retryAttempt < root.maxRetries) {
        root.retryAttempt += 1
        root.playbackStatus = "retrying"
        retryTimer.interval = root.retryAttempt * 2000
        retryTimer.restart()
      } else {
        root.playbackStatus = exitCode === 0 ? "idle" : "error"
        root.trackTitle = ""
      }
    }
  }

  Process { id: ipcProc }

  Process {
    id: cleanupProc
    command: ["rm", "-f", root.ipcSocket]
  }

  Process {
    id: radioSearchProc
    stdout: StdioCollector {
      onStreamFinished: {
        root.remoteLoading = false
        const parsed = Model.parseRadioBrowserJson(text)
        if (parsed.length > 0 || text.trim() === "[]") {
          root.remoteStations = parsed
          root.remoteLoaded = true
          root.remoteError = false
        } else {
          root.remoteError = true
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.remoteLoading = false
        root.remoteError = true
      }
    }
  }

  Timer {
    id: retryTimer
    repeat: false
    onTriggered: {
      if (root.playbackStatus === "retrying" && root.currentStation && !root.userStopping) {
        root.launchBridge(root.currentStation)
      }
    }
  }

  Timer {
    id: searchDebounce
    interval: 360
    repeat: false
    onTriggered: {
      if (root.viewMode === "stations") root.fetchRemoteStations(root.searchQuery)
    }
  }

  onOpenedChanged: {
    if (!opened && viewMode === "stations") viewMode = "player"
  }

  // ---- Bar button
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelVisible: false
    hasVisualContent: true
    fixedWidth: vertical ? -1 : Style.bar.iconSlot
    fixedHeight: vertical ? Style.bar.iconSlot : -1
    tooltipText: root.barTooltip

    SantaHatBarIcon {
      anchors.centerIn: parent
      width: Math.max(Style.bar.iconSize, Math.round((Math.min(parent.width, parent.height) - Style.space(5)) * 0.78))
      height: width
      scale: button.pressScale
      color: root.barForeground
      playing: root.isPlaying || root.isConnecting
      paused: root.isPaused
    }

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.togglePlayPause()
      else if (mouseButton === Qt.MiddleButton) root.toggleMute()
      else root.toggle()
    }
  }

  // ---- Holiday player & station search panel
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(332))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(520))

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: root.viewMode === "stations" ? stationsView.implicitHeight : playerView.implicitHeight

      function focusSearch() {
        searchField.forceActiveFocus()
      }

      onCloseRequested: {
        if (root.viewMode === "stations") root.openPlayer()
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Keys.onPressed: function(event) {
        if (root.viewMode !== "player") return
        if (event.key === Qt.Key_Space) {
          root.togglePlayPause()
          event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_S) {
          root.openStations()
          event.accepted = true
        } else if (event.key === Qt.Key_M) {
          root.toggleMute()
          event.accepted = true
        } else {
          const navKey = Util.readingKey(event)
          if (navKey === Qt.Key_Left) {
            root.stepStation(-1)
            event.accepted = true
          } else if (navKey === Qt.Key_Right) {
            root.stepStation(1)
            event.accepted = true
          }
        }
      }

      // =====================================================================
      // VIEW 1: HOLIDAY PLAYER + CLICKABLE COLORIZED WREATH ("Stations" bow)
      // =====================================================================
      Column {
        id: playerView
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(10)
        visible: root.viewMode === "player"
        opacity: visible ? 1 : 0
        Behavior on opacity {
          NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
        }

        // Festive top accent ribbon (pine green + gold + crimson)
        Row {
          width: parent.width
          height: Style.space(3)
          spacing: Style.space(4)
          Rectangle { width: (parent.width - Style.space(8)) * 0.42; height: parent.height; radius: height / 2; color: root.holidayGreenBright; opacity: 0.85 }
          Rectangle { width: (parent.width - Style.space(8)) * 0.16; height: parent.height; radius: height / 2; color: root.holidayGold; opacity: 0.9 }
          Rectangle { width: (parent.width - Style.space(8)) * 0.42; height: parent.height; radius: height / 2; color: root.holidayRedBright; opacity: 0.85 }
        }

        // Header row: title + live status pill
        Item {
          width: parent.width
          height: Math.max(headerTitle.implicitHeight, statusBadge.implicitHeight)

          PlainText {
            id: headerTitle
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("title")
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }

          Rectangle {
            id: statusBadge
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: statusRow.implicitWidth + Style.space(14)
            implicitHeight: statusRow.implicitHeight + Style.space(6)
            radius: implicitHeight / 2
            color: Qt.rgba(root.statusColor.r, root.statusColor.g, root.statusColor.b, 0.16)
            border.width: 1
            border.color: Qt.rgba(root.statusColor.r, root.statusColor.g, root.statusColor.b, 0.42)

            Row {
              id: statusRow
              anchors.centerIn: parent
              spacing: Style.space(5)

              Rectangle {
                width: Style.space(6)
                height: Style.space(6)
                radius: width / 2
                anchors.verticalCenter: parent.verticalCenter
                color: root.statusColor

                SequentialAnimation on opacity {
                  running: (root.isPlaying || root.isConnecting) && panel.open && Style.duration(1000) > 0
                  loops: Animation.Infinite
                  NumberAnimation { from: 1.0; to: 0.3; duration: Style.duration(850); easing.type: Easing.InOutSine }
                  NumberAnimation { from: 0.3; to: 1.0; duration: Style.duration(850); easing.type: Easing.InOutSine }
                }
              }

              PlainText {
                text: root.statusLabel
                color: root.statusColor
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }
        }

        // Hero clickable colorized wreath with "Stations" bow
        WreathHero {
          anchors.horizontalCenter: parent.horizontalCenter
          width: Style.space(212)
          height: Style.space(208)
          active: panel.open && root.viewMode === "player"
          playing: root.isPlaying
          onClicked: root.openStations()
        }

        // Now playing station card
        Rectangle {
          width: parent.width
          implicitHeight: nowPlayingCol.implicitHeight + Style.space(16)
          radius: Style.cornerRadius
          color: root.holidayCardBg
          border.width: 1
          border.color: root.holidayCardBorder

          Column {
            id: nowPlayingCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Style.space(10)
            spacing: Style.space(3)

            Row {
              width: parent.width
              spacing: Style.space(6)

              PlainText {
                width: parent.width - metaBadge.width - Style.space(6)
                text: root.currentStation ? root.currentStation.name : strings.t("title")
                font.pixelSize: Style.font.body
                font.bold: true
                elide: Text.ElideRight
              }

              PlainText {
                id: metaBadge
                text: root.currentStation && root.currentStation.curated
                  ? strings.t("curatedBadge")
                  : Model.formatStreamMeta(root.currentStation)
                color: root.holidayGold
                font.pixelSize: Style.font.caption
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            PlainText {
              width: parent.width
              text: root.trackTitle !== ""
                ? root.trackTitle
                : (root.currentStation && root.currentStation.subtitle !== ""
                    ? root.currentStation.subtitle
                    : strings.t("chooseStationHint"))
              color: root.trackTitle !== "" ? root.popupText : root.popupDim
              opacity: root.trackTitle !== "" ? 0.92 : 0.85
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
            }
          }
        }

        // Transport controls (Prev / Play-Pause / Stop / Next)
        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(10)

          HolidayIconBtn {
            glyph: "󰒮"
            tooltip: strings.t("previous")
            onClicked: root.stepStation(-1)
          }

          HolidayPrimaryBtn {
            glyph: root.isPlaying ? "󰏤" : (root.isConnecting ? "󰑓" : "󰐊")
            tooltip: root.isPlaying ? strings.t("pause") : strings.t("play")
            active: root.isPlaying || root.isConnecting
            onClicked: root.togglePlayPause()
          }

          HolidayIconBtn {
            glyph: "󰓛"
            tooltip: strings.t("stop")
            enabled: root.isActive
            onClicked: root.stopPlayback()
          }

          HolidayIconBtn {
            glyph: "󰒭"
            tooltip: strings.t("next")
            onClicked: root.stepStation(1)
          }
        }

        // Volume row
        Row {
          width: parent.width
          spacing: Style.space(8)

          PanelActionButton {
            anchors.verticalCenter: parent.verticalCenter
            iconText: root.muted || root.volume === 0 ? "󰖁" : (root.volume < 45 ? "󰖀" : "󰕾")
            fontSize: Style.font.body
            tooltipText: strings.t("mute")
            foreground: root.muted ? root.holidayRedBright : root.holidayGold
            hoverColor: root.popupText
            fontFamily: root.fontFamily
            onClicked: root.toggleMute()
          }

          PanelSlider {
            id: volumeSlider
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - Style.space(76)
            bar: root.bar
            minimum: 0
            maximum: 100
            step: 5
            integer: true
            value: root.muted ? 0 : root.volume
            fillColor: root.muted ? root.popupDim : root.holidayGreenBright
            knobColor: root.holidayGold
            trackColor: Qt.rgba(root.popupText.r, root.popupText.g, root.popupText.b, 0.16)
            onMoved: function(v) { root.setVolumeLevel(v) }
            onReleased: function(v) { root.setVolumeLevel(v) }
            onRightClicked: root.toggleMute()
          }

          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(34)
            horizontalAlignment: Text.AlignRight
            text: Commons.I18n.formatNumber(root.muted ? 0 : Math.round(root.volume)) + "%"
            color: root.popupDim
            font.pixelSize: Style.font.caption
          }
        }
      }

      // =====================================================================
      // VIEW 2: SEARCHABLE CHRISTMAS STATIONS (CURATED + RADIO BROWSER)
      // =====================================================================
      Column {
        id: stationsView
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(8)
        visible: root.viewMode === "stations"
        opacity: visible ? 1 : 0
        Behavior on opacity {
          NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
        }

        // Header with Back button + Refresh button
        Item {
          width: parent.width
          height: Math.max(backBtn.implicitHeight, stationsHeading.implicitHeight)

          Button {
            id: backBtn
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: (Commons.I18n.rightToLeft ? "→ " : "← ") + strings.t("backToPlayer")
            fontSize: Style.font.bodySmall
            foreground: root.popupText
            fontFamily: root.fontFamily
            bordered: true
            onClicked: root.openPlayer()
          }

          PlainText {
            id: stationsHeading
            anchors.centerIn: parent
            text: strings.t("stationsTitle")
            font.pixelSize: Style.font.body
            font.bold: true
          }

          PanelActionButton {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰑐"
            fontSize: Style.font.body
            tooltipText: strings.t("refresh")
            foreground: root.remoteLoading ? root.holidayGold : root.popupDim
            hoverColor: root.popupText
            fontFamily: root.fontFamily
            onClicked: root.fetchRemoteStations(root.searchQuery)
          }
        }

        // Search input
        TextField {
          id: searchField
          width: parent.width
          text: root.searchQuery
          placeholderText: strings.t("searchPlaceholder")
          foreground: root.popupText
          accent: root.holidayGold
          trailingPadding: clearSearchBtn.visible ? clearSearchBtn.width + Style.space(8) : 0
          onTextEdited: root.onSearchTextChanged(text)
          Keys.onEscapePressed: root.openPlayer()
          Keys.onUpPressed: {
            if (root.visibleStations.length > 0)
              root.selectedStationIndex = (root.selectedStationIndex - 1 + root.visibleStations.length) % root.visibleStations.length
          }
          Keys.onDownPressed: {
            if (root.visibleStations.length > 0)
              root.selectedStationIndex = (root.selectedStationIndex + 1) % root.visibleStations.length
          }
          Keys.onReturnPressed: {
            if (root.visibleStations.length > 0) {
              const idx = Math.max(0, Math.min(root.selectedStationIndex, root.visibleStations.length - 1))
              root.activateStationRow(root.visibleStations[idx])
            }
          }
          Keys.onEnterPressed: {
            if (root.visibleStations.length > 0) {
              const idx = Math.max(0, Math.min(root.selectedStationIndex, root.visibleStations.length - 1))
              root.activateStationRow(root.visibleStations[idx])
            }
          }

          PanelActionButton {
            id: clearSearchBtn
            visible: searchField.text !== ""
            anchors.right: parent.right
            anchors.rightMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            iconText: "✕"
            fontSize: Style.font.bodySmall
            foreground: root.popupDim
            hoverColor: root.popupText
            fontFamily: root.fontFamily
            onClicked: {
              searchField.text = ""
              root.onSearchTextChanged("")
              searchField.forceActiveFocus()
            }
          }
        }

        // Status / count strip
        Item {
          width: parent.width
          height: statusInfoText.implicitHeight

          PlainText {
            id: statusInfoText
            anchors.left: parent.left
            text: root.remoteLoading
              ? strings.t("searching")
              : (root.remoteError
                  ? strings.t("offlineNotice")
                  : strings.tn("stationCount", root.visibleStations.length).arg(Commons.I18n.formatNumber(root.visibleStations.length)))
            color: root.remoteError ? root.holidayGold : root.popupDim
            font.pixelSize: Style.font.caption
          }
        }

        // Scrollable stations list
        ListView {
          id: stationList
          width: parent.width
          height: Math.min(Style.space(310), Math.max(Style.space(84), contentHeight))
          clip: true
          spacing: Style.space(4)
          model: root.visibleStations
          currentIndex: root.selectedStationIndex
          boundsBehavior: Flickable.StopAtBounds

          delegate: Rectangle {
            id: rowCard
            required property var modelData
            required property int index

            readonly property bool isCurrent: root.currentStation && root.currentStation.url === modelData.url
            readonly property bool isRowPlaying: isCurrent && root.isPlaying
            readonly property bool isRowConnecting: isCurrent && root.isConnecting
            readonly property bool isRowActive: isRowPlaying || isRowConnecting
            readonly property bool isHighlighted: rowHover.containsMouse || index === root.selectedStationIndex

            width: stationList.width
            implicitHeight: rowContent.implicitHeight + Style.space(12)
            radius: Style.cornerRadius
            color: isRowActive
              ? Qt.rgba(0.17, 0.54, 0.31, 0.30)
              : (isHighlighted ? Qt.rgba(root.popupText.r, root.popupText.g, root.popupText.b, 0.09) : Qt.rgba(root.popupText.r, root.popupText.g, root.popupText.b, 0.03))
            border.width: 1
            border.color: isRowActive
              ? Qt.rgba(0.94, 0.75, 0.27, 0.55)
              : (isHighlighted ? Qt.rgba(root.popupText.r, root.popupText.g, root.popupText.b, 0.16) : "transparent")

            Row {
              id: rowContent
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.margins: Style.space(8)
              spacing: Style.space(8)

              PlainText {
                anchors.verticalCenter: parent.verticalCenter
                text: rowCard.isRowPlaying
                  ? "󰏤"
                  : (rowCard.isRowConnecting ? "󰑓" : (rowCard.modelData.curated ? "★" : "󰝚"))
                color: rowCard.isRowPlaying
                  ? root.holidayGreenBright
                  : (rowCard.isRowConnecting ? root.holidayGold : (rowCard.modelData.curated ? root.holidayGold : root.popupDim))
                font.pixelSize: Style.font.body
              }

              Column {
                width: parent.width - Style.space(26) - rowMeta.width - Style.space(8)
                spacing: Style.space(1)

                PlainText {
                  width: parent.width
                  text: rowCard.modelData.name
                  font.pixelSize: Style.font.bodySmall
                  font.bold: rowCard.isCurrent
                  color: rowCard.isRowActive ? root.holidayGold : root.popupText
                  elide: Text.ElideRight
                }

                PlainText {
                  width: parent.width
                  text: rowCard.modelData.subtitle
                  color: root.popupDim
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

              PlainText {
                id: rowMeta
                anchors.verticalCenter: parent.verticalCenter
                text: Model.formatStreamMeta(rowCard.modelData)
                color: root.popupDim
                font.pixelSize: Style.font.caption
              }
            }

            MouseArea {
              id: rowHover
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onEntered: root.selectedStationIndex = rowCard.index
              onClicked: root.activateStationRow(rowCard.modelData)
              onDoubleClicked: {
                if (!rowCard.isRowActive) root.playStation(rowCard.modelData)
                root.openPlayer()
              }
            }
          }

          PlainText {
            anchors.centerIn: parent
            visible: root.visibleStations.length === 0 && !root.remoteLoading
            text: strings.t("noMatches")
            color: root.popupDim
            font.pixelSize: Style.font.bodySmall
          }
        }

        // Compact mini now-playing bar at bottom of stations view
        Rectangle {
          width: parent.width
          visible: root.isActive && root.currentStation !== null
          implicitHeight: Style.space(34)
          radius: Style.cornerRadius
          color: root.holidayCardBg
          border.width: 1
          border.color: root.holidayCardBorder

          Row {
            anchors.fill: parent
            anchors.leftMargin: Style.space(10)
            anchors.rightMargin: Style.space(6)
            spacing: Style.space(8)

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              text: "󰝚"
              color: root.holidayGold
              font.pixelSize: Style.font.bodySmall
            }

            PlainText {
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width - Style.space(64)
              text: root.trackTitle !== "" ? root.trackTitle : (root.currentStation ? root.currentStation.name : "")
              font.pixelSize: Style.font.caption
              font.bold: true
              elide: Text.ElideRight

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openPlayer()
              }
            }

            PanelActionButton {
              anchors.verticalCenter: parent.verticalCenter
              iconText: root.isPlaying ? "󰏤" : (root.isConnecting ? "󰑓" : "󰐊")
              fontSize: Style.font.bodySmall
              tooltipText: root.isPlaying ? strings.t("pause") : strings.t("play")
              foreground: root.holidayGold
              hoverColor: root.popupText
              fontFamily: root.fontFamily
              onClicked: root.togglePlayPause()
            }
          }
        }
      }
    }
  }

  // ---- Reusable local components (all Text uses Text.PlainText)
  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.popupText
    font.family: root.fontFamily
  }

  component HolidayIconBtn: Rectangle {
    id: iconBtn
    property string glyph: ""
    property string tooltip: ""
    signal clicked()

    width: Style.space(38)
    height: Style.space(34)
    radius: Style.cornerRadius
    opacity: enabled ? 1.0 : 0.42
    color: iconBtnArea.pressed
      ? Qt.rgba(root.holidayGreen.r, root.holidayGreen.g, root.holidayGreen.b, 0.35)
      : (iconBtnArea.containsMouse ? Qt.rgba(root.popupText.r, root.popupText.g, root.popupText.b, 0.12) : Qt.rgba(root.popupText.r, root.popupText.g, root.popupText.b, 0.05))
    border.width: 1
    border.color: iconBtnArea.containsMouse ? root.holidayCardBorder : Qt.rgba(root.popupText.r, root.popupText.g, root.popupText.b, 0.12)
    scale: iconBtnArea.pressed ? 0.95 : 1.0

    Behavior on scale { NumberAnimation { duration: Style.duration(100); easing.type: Easing.OutCubic } }

    PlainText {
      anchors.centerIn: parent
      text: iconBtn.glyph
      font.pixelSize: Style.font.subtitle
    }

    MouseArea {
      id: iconBtnArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: iconBtn.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: if (iconBtn.enabled) iconBtn.clicked()
    }
  }

  component HolidayPrimaryBtn: Rectangle {
    id: primaryBtn
    property string glyph: ""
    property string tooltip: ""
    property bool active: false
    signal clicked()

    width: Style.space(52)
    height: Style.space(38)
    radius: Style.space(19)
    color: primaryArea.pressed
      ? "#9e1624"
      : (primaryArea.containsMouse ? root.holidayRedBright : root.holidayRed)
    border.width: 1.5
    border.color: root.holidayGold
    scale: primaryArea.pressed ? 0.95 : (primaryArea.containsMouse ? 1.04 : 1.0)

    Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

    PlainText {
      anchors.centerIn: parent
      text: primaryBtn.glyph
      color: "#fff8e7"
      font.pixelSize: Style.font.title
    }

    MouseArea {
      id: primaryArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: primaryBtn.clicked()
    }
  }

  // Large colorized wreath with twinkling fairy lights, musical note, and
  // stylized crimson "Stations" bow — clicking opens the searchable station list.
  component WreathHero: Item {
    id: hero
    property bool active: false
    property bool playing: false
    signal clicked()

    readonly property bool twinkleActive: active && Style.duration(1000) > 0

    // Gentle twinkling warm fairy lights nestled around the evergreen ring
    readonly property var fairyLights: [
      [0.50, 0.16, 1700, 100],
      [0.72, 0.24, 2100, 600],
      [0.78, 0.44, 1900, 1100],
      [0.70, 0.62, 2300, 350],
      [0.30, 0.62, 1850, 900],
      [0.22, 0.44, 2200, 200],
      [0.28, 0.24, 1950, 750]
    ]

    // Lock coordinates to artwork pixels even in RTL locales
    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    Item {
      id: heroScaleWrap
      anchors.fill: parent
      scale: heroArea.pressed ? 0.97 : (heroArea.containsMouse ? 1.03 : 1.0)

      Behavior on scale {
        NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic }
      }

      // Soft warm hover/playing aura behind the wreath
      Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height * 0.08
        width: parent.width * 0.72
        height: width
        radius: width / 2
        color: root.holidayGold
        opacity: heroArea.containsMouse ? 0.16 : (hero.playing ? 0.12 : 0.05)

        Behavior on opacity {
          NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
        }
      }

      Image {
        id: wreathArt
        anchors.fill: parent
        source: Qt.resolvedUrl("assets/wreath-hero.svg")
        sourceSize.width: Math.max(260, Math.round(width * 2))
        sourceSize.height: Math.max(256, Math.round(height * 2))
        fillMode: Image.PreserveAspectFit
        smooth: true
        mipmap: true
      }

      Repeater {
        model: hero.fairyLights
        delegate: Rectangle {
          id: spark
          required property var modelData
          readonly property real dotSize: Math.max(5, hero.width * 0.036)
          x: hero.width * modelData[0] - dotSize / 2
          y: hero.height * modelData[1] - dotSize / 2
          width: dotSize
          height: dotSize
          radius: dotSize / 2
          color: "#fff2b3"
          opacity: hero.playing ? 0.85 : 0.45

          SequentialAnimation on opacity {
            running: hero.twinkleActive
            loops: Animation.Infinite
            PauseAnimation { duration: Style.duration(spark.modelData[3]) }
            NumberAnimation {
              from: 0.2
              to: hero.playing ? 0.98 : 0.72
              duration: Math.max(400, Style.duration(Math.round(spark.modelData[2] / 2)))
              easing.type: Easing.InOutSine
            }
            NumberAnimation {
              from: hero.playing ? 0.98 : 0.72
              to: 0.2
              duration: Math.max(400, Style.duration(Math.round(spark.modelData[2] / 2)))
              easing.type: Easing.InOutSine
            }
          }
        }
      }

      // Crisp localized "Stations" label centered right on the stylized crimson bow ribbon
      PlainText {
        id: bowLabel
        x: hero.width * 0.28
        y: hero.height * 0.695
        width: hero.width * 0.44
        height: hero.height * 0.105
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: strings.t("stations")
        color: heroArea.containsMouse ? "#ffffff" : "#fff5d6"
        font.pixelSize: Math.max(11, Math.round(hero.width * 0.064))
        font.bold: true
        font.letterSpacing: 0.6
        style: Text.Outline
        styleColor: "#6e0a15"
      }
    }

    MouseArea {
      id: heroArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: hero.clicked()
    }
  }
}
