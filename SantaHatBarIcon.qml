import QtQuick

// Crisp vector Santa hat icon for the bar.
// Renders in the bar's foreground when idle (with clean cutout separations so
// the brim, hat body, and pom-pom read clearly), and lights up in festive
// crimson and snow-white when a Christmas stream is playing.
Canvas {
  id: root

  property color color: "#ffffff"
  property bool playing: false
  property bool paused: false

  onColorChanged: requestPaint()
  onPlayingChanged: requestPaint()
  onPausedChanged: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()

  onPaint: {
    var ctx = getContext("2d")
    ctx.reset()
    ctx.clearRect(0, 0, width, height)

    var s = Math.min(width, height)
    if (s <= 0) return
    var ox = (width - s) / 2
    var oy = (height - s) / 2
    ctx.save()
    ctx.translate(ox, oy)
    ctx.scale(s / 24.0, s / 24.0)

    var active = root.playing && !root.paused
    var hatColor = active ? "#e33443" : root.color
    var trimColor = active ? "#f5f7fa" : root.color

    // 1. Slouching conical hat body
    ctx.fillStyle = hatColor
    ctx.beginPath()
    ctx.moveTo(4.0, 16.8)
    ctx.bezierCurveTo(5.0, 9.2, 10.0, 3.6, 15.6, 4.4)
    ctx.bezierCurveTo(19.0, 4.9, 20.6, 7.6, 20.3, 11.4)
    ctx.lineTo(17.5, 11.6)
    ctx.bezierCurveTo(17.4, 9.5, 16.5, 8.6, 15.2, 9.0)
    ctx.bezierCurveTo(14.6, 11.6, 15.8, 14.3, 17.6, 16.8)
    ctx.closePath()
    ctx.fill()

    // 2. Crisp cutout halo behind brim + pom-pom so they separate cleanly in monochrome
    ctx.save()
    ctx.globalCompositeOperation = "destination-out"
    ctx.strokeStyle = "#000000"
    ctx.fillStyle = "#000000"
    ctx.lineWidth = 1.9
    ctx.lineJoin = "round"
    drawBrim(ctx, true)
    drawPom(ctx, true)
    ctx.restore()

    // 3. Fluffy cuff/brim along the bottom
    ctx.fillStyle = trimColor
    drawBrim(ctx, false)

    // 4. Fluffy round pom-pom at the drooping tip
    ctx.fillStyle = trimColor
    drawPom(ctx, false)

    ctx.restore()
  }

  function drawBrim(ctx, strokeHalo) {
    // Soft rounded pill cuff
    var x = 2.6, y = 16.4, w = 15.8, h = 4.4, r = 2.2
    ctx.beginPath()
    ctx.moveTo(x + r, y)
    ctx.lineTo(x + w - r, y)
    ctx.arc(x + w - r, y + r, r, -Math.PI / 2, Math.PI / 2, false)
    ctx.lineTo(x + r, y + h)
    ctx.arc(x + r, y + r, r, Math.PI / 2, Math.PI * 1.5, false)
    ctx.closePath()
    if (strokeHalo) ctx.stroke()
    ctx.fill()
  }

  function drawPom(ctx, strokeHalo) {
    ctx.beginPath()
    ctx.arc(19.5, 12.6, 2.45, 0, Math.PI * 2)
    ctx.closePath()
    if (strokeHalo) ctx.stroke()
    ctx.fill()
  }
}
