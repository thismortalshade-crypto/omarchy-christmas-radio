.pragma library

var MAX_REMOTE_STATIONS = 36
var MAX_NAME_LEN = 72
var MAX_META_LEN = 96
var MAX_URL_LEN = 512

var CURATED_STATIONS = [
  {
    id: "curated-somafm-lounge",
    name: "SomaFM Christmas Lounge",
    subtitle: "Chilled holiday grooves & lounge",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://ice1.somafm.com/christmas-128-mp3",
    tags: "lounge chill ambient holiday somafm",
    curated: true
  },
  {
    id: "curated-somafm-soul",
    name: "SomaFM Jolly Ol' Soul",
    subtitle: "Classic holiday soul, R&B & funk",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://ice1.somafm.com/jollysoul-128-mp3",
    tags: "soul rnb funk motown holiday somafm",
    curated: true
  },
  {
    id: "curated-somafm-frisko",
    name: "SomaFM Xmas in Frisko",
    subtitle: "Eclectic, indie & quirky Christmas",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://ice1.somafm.com/xmasinfrisko-128-mp3",
    tags: "indie eclectic alternative quirky somafm",
    curated: true
  },
  {
    id: "curated-christmas-fm",
    name: "Christmas FM Non-Stop",
    subtitle: "24/7 festive favorites & classics",
    country: "FI",
    codec: "AAC",
    bitrate: 128,
    url: "https://xmas-node1.zip.wf/live.aac",
    tags: "pop classics hits festive nonstop",
    curated: true
  },
  {
    id: "curated-classical-xmas",
    name: "Classical Christmas FM",
    subtitle: "Orchestral & choral holiday music",
    country: "IE",
    codec: "MP3",
    bitrate: 128,
    url: "https://christmasfm.cdnstream1.com/2550_128.mp3",
    tags: "classical orchestral choir carols instrumental",
    curated: true
  },
  {
    id: "curated-181-classics",
    name: "181.FM Christmas Classics",
    subtitle: "Traditional Christmas favorites",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://listen.181fm.com/181-xtraditional_128k.mp3",
    tags: "traditional classics carols family 181fm",
    curated: true
  },
  {
    id: "curated-181-standards",
    name: "181.FM Christmas Standards",
    subtitle: "Crooners, big band & timeless vocals",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://listen.181fm.com/181-xstandards_128k.mp3",
    tags: "standards crooners sinatra bing nat king cole jazz",
    curated: true
  },
  {
    id: "curated-181-jazz",
    name: "181.FM Christmas Smooth Jazz",
    subtitle: "Warm jazz holiday instrumentals",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://listen.181fm.com/181-xsmooth_128k.mp3",
    tags: "jazz smooth instrumental cozy fireplace",
    curated: true
  },
  {
    id: "curated-181-oldies",
    name: "181.FM Christmas Oldies",
    subtitle: "Retro 50s, 60s & 70s holiday hits",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://listen.181fm.com/181-xoldies_128k.mp3",
    tags: "oldies retro 50s 60s 70s vintage",
    curated: true
  },
  {
    id: "curated-181-mix",
    name: "181.FM Christmas Mix",
    subtitle: "Modern & classic holiday mix",
    country: "US",
    codec: "MP3",
    bitrate: 128,
    url: "https://listen.181fm.com/181-xmix_128k.mp3",
    tags: "mix pop modern hits holiday",
    curated: true
  },
  {
    id: "curated-0n-christmas",
    name: "0N Christmas Radio",
    subtitle: "Non-stop European & pop holiday hits",
    country: "DE",
    codec: "MP3",
    bitrate: 128,
    url: "https://0n-christmas.radionetz.de/0n-christmas.mp3",
    tags: "pop hits europe germany weihnachten",
    curated: true
  }
]

function sanitizeText(raw, maxLen) {
  if (raw === undefined || raw === null) return ""
  var limit = maxLen || MAX_META_LEN
  var text = String(raw)
    .replace(/[\u0000-\u001F\u007F]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
  if (text.length > limit) text = text.slice(0, limit - 1).trim() + "…"
  return text
}

// Neutralize HTML/rich-text markup before passing dynamic text to shared
// shell surfaces (tooltips, etc.) whose internal Text format we don't control.
function neutralizeMarkup(raw, maxLen) {
  return sanitizeText(raw, maxLen)
    .replace(/&/g, "and")
    .replace(/[<>]/g, "")
}

function isSafeStreamUrl(raw) {
  if (typeof raw !== "string") return false
  var url = raw.trim()
  if (url.length < 10 || url.length > MAX_URL_LEN) return false
  if (!/^https?:\/\/[^\s"'<>\\`]+$/i.test(url)) return false

  // Extract authority without path/query/fragment
  var m = url.match(/^https?:\/\/([^/?#]+)/i)
  if (!m) return false
  var authority = m[1]
  // Reject embedded credentials
  if (authority.indexOf("@") >= 0) return false

  var host = (authority.charAt(0) === "["
    ? authority.replace(/^\[([^\]]+)\](?::\d+)?$/, "$1")
    : authority.replace(/:\d+$/, "")).toLowerCase()
  if (!host || host === "localhost" || /\.local$|\.internal$|\.localhost$/.test(host)) return false
  // Quick static guard for obvious private/loopback/link-local literal IPs;
  // full DNS + redirect public-IP enforcement happens at connection time in stream_bridge.py.
  if (/^(0\.|10\.|127\.|169\.254\.|192\.168\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.|172\.(1[6-9]|2\d|3[01])\.)/.test(host)) return false
  if (/^(::1|::|fe80:|fc|fd|::ffff:)/.test(host)) return false
  return true
}

function normalizeUrlKey(url) {
  return String(url || "").trim().toLowerCase().replace(/^http:\/\//, "https://").replace(/\/+$/, "")
}

function parseRadioBrowserJson(rawText) {
  if (!rawText || typeof rawText !== "string") return []
  var list
  try {
    list = JSON.parse(rawText)
  } catch (e) {
    return []
  }
  if (!Array.isArray(list)) return []

  var out = []
  var seen = {}
  for (var i = 0; i < list.length && out.length < MAX_REMOTE_STATIONS; i++) {
    var item = list[i]
    if (!item || typeof item !== "object") continue
    if (Number(item.hls) === 1) continue

    var streamUrl = sanitizeText(item.url_resolved || item.url || "", MAX_URL_LEN)
    if (!isSafeStreamUrl(streamUrl)) continue
    if (/\.m3u8(\?|$)/i.test(streamUrl)) continue

    var key = normalizeUrlKey(streamUrl)
    if (seen[key]) continue
    seen[key] = true

    var name = sanitizeText(item.name || "", MAX_NAME_LEN)
    if (name === "") continue

    var codec = sanitizeText(item.codec || "", 12).toUpperCase()
    var bitrate = Number(item.bitrate)
    if (!isFinite(bitrate) || bitrate < 0 || bitrate > 10000) bitrate = 0
    var country = sanitizeText(item.countrycode || "", 4).toUpperCase()
    var tags = sanitizeText(item.tags || "", MAX_META_LEN)
    var subtitle = tags !== ""
      ? tags.split(",").map(function(t) { return t.trim() }).filter(Boolean).slice(0, 3).join(" · ")
      : (country !== "" ? country : "Christmas Radio")

    out.push({
      id: "rb-" + sanitizeText(item.stationuuid || String(i), 48),
      name: name,
      subtitle: sanitizeText(subtitle, MAX_META_LEN),
      country: country,
      codec: codec,
      bitrate: Math.round(bitrate),
      url: streamUrl,
      tags: tags.toLowerCase(),
      curated: false
    })
  }
  return out
}

function filterStations(stations, query) {
  var q = sanitizeText(query || "", 64).toLowerCase()
  if (q === "") return stations.slice()
  var terms = q.split(" ").filter(Boolean)
  var out = []
  for (var i = 0; i < stations.length; i++) {
    var st = stations[i]
    var haystack = (
      (st.name || "") + " " +
      (st.subtitle || "") + " " +
      (st.country || "") + " " +
      (st.tags || "") + " " +
      (st.codec || "")
    ).toLowerCase()
    var matched = true
    for (var j = 0; j < terms.length; j++) {
      if (haystack.indexOf(terms[j]) < 0) {
        matched = false
        break
      }
    }
    if (matched) out.push(st)
  }
  return out
}

function mergeStations(curated, remote, query) {
  var localMatches = filterStations(curated, query)
  var seen = {}
  var out = []
  for (var i = 0; i < localMatches.length; i++) {
    var c = localMatches[i]
    seen[normalizeUrlKey(c.url)] = true
    out.push(c)
  }
  var remoteList = Array.isArray(remote) ? remote : []
  for (var k = 0; k < remoteList.length; k++) {
    var r = remoteList[k]
    var key = normalizeUrlKey(r.url)
    if (seen[key]) continue
    seen[key] = true
    out.push(r)
  }
  return out
}

function radioBrowserUrl(query) {
  var q = sanitizeText(query || "", 48)
  var base = "https://de1.api.radio-browser.info/json/stations/search?tag=christmas&hidebroken=true&order=votes&reverse=true&limit=40"
  if (q !== "") base += "&name=" + encodeURIComponent(q)
  return base
}

function formatStreamMeta(station) {
  if (!station) return ""
  var parts = []
  if (station.country) parts.push(station.country)
  if (station.codec) parts.push(station.codec)
  if (station.bitrate && station.bitrate > 0) parts.push(station.bitrate + "k")
  return parts.join(" · ")
}
