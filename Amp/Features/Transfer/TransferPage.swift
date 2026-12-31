import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Renders the exact official `AmpLogo` asset (light and dark variants) as PNG bytes for the local transfer page.
enum TransferBrandLogo {
    static let light: Data = load(dark: false)
    static let dark: Data = load(dark: true)

    private static func load(dark: Bool) -> Data {
        #if canImport(UIKit)
        let traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        if let image = UIImage(named: "AmpLogo", in: .main, compatibleWith: traits),
           let png = image.pngData() {
            return png
        }
        #endif
        return Data()
    }
}

/// The transfer page served to the computer's browser, styled with amp's native Liquid Glass
/// aesthetic, app palettes (light & dark), and exact bundled brand icon.
/// Self-contained (inline CSS, SVG and JS, zero external requests), so it works offline under
/// strict Content-Security-Policy. It holds no secret: the session token comes from the QR link's
/// #fragment (never sent in the URL) or from typing the pairing code, and is kept in
/// sessionStorage for this tab only. File names are always inserted as text, never as HTML.
enum TransferPage {
    static let html = Data(source.utf8)

    private static let source = ##"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="description" content="Send music directly from your computer to amp on your iPhone over local Wi-Fi.">
<title>amp · Wi-Fi Transfer</title>
<link rel="icon" type="image/png" href="/logo-light.png" media="(prefers-color-scheme: light)">
<link rel="icon" type="image/png" href="/logo-dark.png" media="(prefers-color-scheme: dark)">
<style>
:root {
  color-scheme: light dark;
  --bg: #f4f5f8;
  --bg-accent-1: rgba(0, 178, 255, 0.08);
  --bg-accent-2: rgba(255, 45, 118, 0.07);
  --surface: rgba(255, 255, 255, 0.78);
  --surface-strong: rgba(255, 255, 255, 0.94);
  --surface-subtle: rgba(18, 19, 22, 0.045);
  --surface-hover: rgba(18, 19, 22, 0.075);
  --text: #121316;
  --muted: #5b606b;
  --subtle: #888e9b;
  --primary: #121316;
  --on-primary: #ffffff;
  --line: rgba(18, 19, 22, 0.09);
  --line-strong: rgba(18, 19, 22, 0.16);
  --glass-highlight: rgba(255, 255, 255, 0.85);
  --shadow: 0 24px 60px rgba(16, 18, 22, 0.07), 0 2px 10px rgba(16, 18, 22, 0.04);
  --ok: #1b873f;
  --ok-bg: rgba(27, 135, 63, 0.10);
  --warn: #9a5b00;
  --warn-bg: rgba(154, 91, 0, 0.10);
  --err: #c92a2a;
  --err-bg: rgba(201, 42, 42, 0.10);
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #0c0e12;
    --bg-accent-1: rgba(0, 186, 255, 0.11);
    --bg-accent-2: rgba(255, 42, 122, 0.09);
    --surface: rgba(24, 27, 34, 0.72);
    --surface-strong: rgba(30, 34, 43, 0.92);
    --surface-subtle: rgba(248, 249, 250, 0.055);
    --surface-hover: rgba(248, 249, 250, 0.10);
    --text: #f8f9fa;
    --muted: #9aa0ae;
    --subtle: #6c7280;
    --primary: #f8f9fa;
    --on-primary: #101216;
    --line: rgba(255, 255, 255, 0.09);
    --line-strong: rgba(255, 255, 255, 0.18);
    --glass-highlight: rgba(255, 255, 255, 0.11);
    --shadow: 0 28px 70px rgba(0, 0, 0, 0.48), 0 2px 12px rgba(0, 0, 0, 0.30);
    --ok: #5dd382;
    --ok-bg: rgba(93, 211, 130, 0.14);
    --warn: #f0b156;
    --warn-bg: rgba(240, 177, 86, 0.14);
    --err: #ff7676;
    --err-bg: rgba(255, 118, 118, 0.14);
  }
}
* { box-sizing: border-box; }
html, body { height: 100%; }
body {
  margin: 0;
  font: 15px/1.5 -apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro Display", system-ui, "Segoe UI", Roboto, sans-serif;
  -webkit-font-smoothing: antialiased;
  background-color: var(--bg);
  background-image:
    radial-gradient(640px 420px at 18% -6%, var(--bg-accent-1), transparent 70%),
    radial-gradient(620px 420px at 84% 4%, var(--bg-accent-2), transparent 70%);
  background-attachment: fixed;
  color: var(--text);
}
main {
  max-width: 720px;
  margin: 0 auto;
  padding: 52px 20px 72px;
}
header.hero {
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
  margin-bottom: 30px;
}
.brand-logo {
  display: block;
  width: 72px;
  height: 72px;
  border-radius: 17px;
  margin-bottom: 16px;
  box-shadow: 0 12px 28px rgba(0, 0, 0, 0.16);
  user-select: none;
  -webkit-user-drag: none;
}
h1 {
  font-size: 28px;
  font-weight: 700;
  letter-spacing: -0.025em;
  margin: 0 0 6px;
}
.sub {
  color: var(--muted);
  font-size: 15px;
  max-width: 480px;
  margin: 0;
}
.status-chip {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  margin-top: 14px;
  padding: 5px 12px;
  border-radius: 999px;
  font-size: 12.5px;
  font-weight: 600;
  background: var(--surface-subtle);
  border: 1px solid var(--line);
  color: var(--muted);
}
.status-chip .dot {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--subtle);
}
.status-chip.live {
  color: var(--ok);
  background: var(--ok-bg);
  border-color: transparent;
}
.status-chip.live .dot { background: var(--ok); }

.card {
  background: var(--surface);
  -webkit-backdrop-filter: blur(28px) saturate(160%);
  backdrop-filter: blur(28px) saturate(160%);
  border: 1px solid var(--line);
  box-shadow: var(--shadow), inset 0 1px 0 var(--glass-highlight);
  border-radius: 26px;
  padding: 26px;
  margin-bottom: 18px;
  transition: transform 0.2s ease, border-color 0.2s ease;
}

/* Pairing Card */
.pair-wrap {
  text-align: center;
  padding: 6px 0 2px;
}
.pair-title {
  font-size: 16px;
  font-weight: 600;
  margin: 0 0 4px;
}
.pair-hint {
  font-size: 13.5px;
  color: var(--muted);
  margin: 0 0 20px;
}
.pair-controls {
  display: flex;
  gap: 10px;
  flex-wrap: wrap;
  align-items: center;
  justify-content: center;
}
input#code {
  font: inherit;
  font-variant-numeric: tabular-nums;
  font-size: 26px;
  font-weight: 700;
  letter-spacing: 0.32em;
  padding: 11px 14px 11px calc(14px + 0.32em);
  width: 224px;
  text-align: center;
  border-radius: 16px;
  border: 1.5px solid var(--line-strong);
  background: var(--surface-strong);
  color: var(--text);
  outline: none;
  transition: border-color 0.16s ease, box-shadow 0.16s ease;
}
input#code::placeholder {
  color: var(--subtle);
  opacity: 0.45;
  font-weight: 500;
}
input#code:focus {
  border-color: var(--primary);
  box-shadow: 0 0 0 4px var(--surface-subtle);
}

/* Buttons */
button {
  font: inherit;
  font-size: 14.5px;
  font-weight: 600;
  letter-spacing: -0.01em;
  border: 1px solid var(--line);
  border-radius: 999px;
  padding: 11px 20px;
  cursor: pointer;
  background: var(--surface-subtle);
  color: var(--text);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 7px;
  transition: transform 0.12s ease, background-color 0.15s ease, opacity 0.15s ease;
}
button:hover:not(:disabled) { background: var(--surface-hover); }
button:active:not(:disabled) { transform: scale(0.97); }
button.primary {
  background: var(--primary);
  color: var(--on-primary);
  border-color: transparent;
  padding: 12px 24px;
}
button.primary:hover:not(:disabled) { opacity: 0.90; background: var(--primary); }
button:disabled { opacity: 0.38; cursor: default; }

/* Drop Zone */
.drop {
  border: 1.5px dashed var(--line-strong);
  border-radius: 20px;
  padding: 36px 24px;
  text-align: center;
  background: var(--surface-subtle);
  transition: border-color 0.18s ease, background-color 0.18s ease, transform 0.18s ease;
}
.drop.over {
  border-color: var(--primary);
  background: var(--surface-hover);
  transform: scale(1.008);
}
.drop-icon {
  width: 44px;
  height: 44px;
  border-radius: 13px;
  background: var(--surface-strong);
  border: 1px solid var(--line);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  margin-bottom: 12px;
  color: var(--text);
}
.drop-title {
  font-size: 16.5px;
  font-weight: 600;
  letter-spacing: -0.01em;
  margin-bottom: 4px;
}
.formats {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
  justify-content: center;
  margin: 12px 0 18px;
}
.formats span {
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.03em;
  padding: 3px 8px;
  border-radius: 6px;
  background: var(--surface-strong);
  border: 1px solid var(--line);
  color: var(--muted);
}
.row {
  display: flex;
  gap: 10px;
  flex-wrap: wrap;
  align-items: center;
  justify-content: center;
}

/* Queue / Transfer List */
.list-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  margin-bottom: 12px;
}
.summary {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
  align-items: center;
  font-size: 13px;
  font-weight: 600;
}
.summary span:not(:empty) {
  padding: 4px 10px;
  border-radius: 999px;
  background: var(--surface-subtle);
}
.summary span.ok:not(:empty) { background: var(--ok-bg); color: var(--ok); }
.summary span.warn:not(:empty) { background: var(--warn-bg); color: var(--warn); }
.summary span.err:not(:empty) { background: var(--err-bg); color: var(--err); }

.bar {
  height: 6px;
  background: var(--surface-subtle);
  border-radius: 999px;
  overflow: hidden;
  margin-top: 6px;
}
.bar.overall {
  height: 7px;
  margin: 0 0 16px;
}
.bar i {
  display: block;
  height: 100%;
  width: 0;
  border-radius: 999px;
  background: var(--primary);
  transition: width 0.18s ease;
}

.actions-bar {
  display: flex;
  gap: 8px;
  flex-wrap: wrap;
  align-items: center;
  margin-bottom: 16px;
}

table {
  width: 100%;
  border-collapse: collapse;
  font-size: 13.5px;
}
td {
  padding: 11px 6px;
  border-top: 1px solid var(--line);
  vertical-align: middle;
}
td.name {
  word-break: break-word;
  font-weight: 500;
  padding-left: 2px;
}
td.size {
  white-space: nowrap;
  font-variant-numeric: tabular-nums;
  color: var(--muted);
  width: 88px;
  text-align: right;
  font-size: 12.5px;
}
td.state {
  width: 210px;
  padding-left: 14px;
}
td.state > div:first-child {
  font-size: 12.5px;
  font-weight: 500;
}
td.act {
  width: 38px;
  text-align: right;
  padding-right: 0;
}
td.act button {
  width: 28px;
  height: 28px;
  padding: 0;
  border-radius: 50%;
  font-size: 16px;
  line-height: 1;
  color: var(--muted);
  border-color: transparent;
  background: transparent;
}
td.act button:hover:not(:disabled) {
  background: var(--surface-hover);
  color: var(--text);
}

.ok { color: var(--ok); }
.warn { color: var(--warn); }
.err { color: var(--err); }
.muted { color: var(--muted); }
.msg-err {
  margin: 14px 0 0;
  font-size: 13.5px;
  font-weight: 500;
  color: var(--err);
  text-align: center;
}
.msg-err:empty { display: none; }
footer.foot {
  text-align: center;
  font-size: 12.5px;
  color: var(--subtle);
  margin-top: 22px;
}
.hidden { display: none !important; }

@media (max-width: 560px) {
  main { padding: 32px 14px 48px; }
  .card { padding: 20px 16px; border-radius: 22px; }
  td.state { width: 135px; padding-left: 10px; }
  td.size { display: none; }
}
</style>
</head>
<body>
<main>
  <header class="hero">
    <picture>
      <source srcset="/logo-dark.png" media="(prefers-color-scheme: dark)">
      <img class="brand-logo" src="/logo-light.png" alt="amp" width="72" height="72">
    </picture>
    <h1>Wi-Fi Transfer</h1>
    <p class="sub">Send music from this computer straight to your iPhone over local Wi-Fi. Nothing goes through the internet.</p>
    <div id="connBadge" class="status-chip"><span class="dot"></span><span id="connText">Pairing required</span></div>
  </header>

  <section id="pairCard" class="card hidden">
    <div class="pair-wrap">
      <p class="pair-title">Enter the 6-digit code shown in amp</p>
      <p class="pair-hint">Open Settings → Wi-Fi Transfer on your iPhone to see your session code.</p>
      <div class="pair-controls">
        <input id="code" type="text" inputmode="numeric" maxlength="6" placeholder="000000" autocomplete="off" aria-label="6-digit pairing code">
        <button id="pairBtn" class="primary">Connect</button>
      </div>
      <p id="pairMsg" class="msg-err"></p>
    </div>
  </section>

  <section id="pickCard" class="card hidden">
    <div id="drop" class="drop">
      <div class="drop-icon" aria-hidden="true">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
          <path d="M9 18V5l12-2v13"></path>
          <circle cx="6" cy="18" r="3"></circle>
          <circle cx="18" cy="16" r="3"></circle>
        </svg>
      </div>
      <div class="drop-title">Drop music files or folders here</div>
      <div class="muted">Saved directly to Files › On My iPhone › amp</div>
      <div class="formats" aria-label="Supported formats">
        <span>FLAC</span><span>ALAC / M4A</span><span>WAV</span><span>AIFF</span><span>MP3</span><span>AAC</span><span>OGG / OPUS</span>
      </div>
      <div class="row">
        <button id="pickFiles" class="primary">Choose files</button>
        <button id="pickFolder" class="hidden">Choose a folder</button>
      </div>
    </div>
    <input id="fileInput" type="file" multiple accept=".mp3,.flac,.m4a,.aac,.wav,.aif,.aiff,.ogg,.oga,.opus,audio/*" class="hidden">
    <input id="folderInput" type="file" multiple class="hidden">
  </section>

  <section id="listCard" class="card hidden">
    <div class="list-head">
      <div class="summary">
        <span id="sumTotal"></span><span id="sumOk" class="ok"></span><span id="sumDup" class="warn"></span><span id="sumErr" class="err"></span>
      </div>
    </div>
    <div class="bar overall"><i id="overall"></i></div>
    <div class="actions-bar">
      <button id="startBtn" class="primary">Send to iPhone</button>
      <button id="cancelAll">Cancel</button>
      <button id="clearBtn">Clear list</button>
    </div>
    <table><tbody id="rows"></tbody></table>
  </section>

  <p id="fatal" class="msg-err"></p>
  <footer class="foot">Keep amp open on your iPhone until the transfer completes.</footer>
</main>
<script>
(function () {
  "use strict";
  var AUDIO = ["mp3","flac","m4a","aac","wav","aif","aiff","ogg","oga","opus"];
  var PARALLEL = 4;
  var token = null;
  var items = [];
  var running = 0;
  var sending = false;
  function el(id) { return document.getElementById(id); }
  function show(id, on) { el(id).classList.toggle("hidden", !on); }
  function ext(name) { var i = name.lastIndexOf("."); return i < 0 ? "" : name.slice(i + 1).toLowerCase(); }
  function human(n) { var u = ["B","KB","MB","GB"]; var i = 0; while (n >= 1024 && i < 3) { n /= 1024; i++; } return (i ? n.toFixed(1) : n) + " " + u[i]; }
  function headers(xhr) { xhr.setRequestHeader("X-Amp-Transfer", "1"); if (token) xhr.setRequestHeader("X-Transfer-Token", token); }

  function readToken() {
    var m = /(?:^|[#&])t=([A-Za-z0-9_-]{20,})/.exec(location.hash);
    if (m) {
      token = m[1];
      try { sessionStorage.setItem("ampToken", token); } catch (e) {}
      history.replaceState(null, "", location.pathname);
    } else {
      try { token = sessionStorage.getItem("ampToken"); } catch (e) {}
    }
  }

  function pingPhone() {
    if (!token) return;
    var xhr = new XMLHttpRequest();
    xhr.open("POST", "/api/ping");
    headers(xhr);
    xhr.onload = function () {
      if (xhr.status === 401) {
        var r = parse(xhr);
        lost(r.message);
      }
    };
    xhr.send();
  }

  function setPaired(on) {
    show("pairCard", !on);
    show("pickCard", on);
    show("listCard", on && items.length > 0);
    var badge = el("connBadge");
    badge.classList.toggle("live", on);
    el("connText").textContent = on ? "Connected to iPhone" : "Pairing required";
    if (on) { pingPhone(); }
    else { setTimeout(function () { try { el("code").focus(); } catch (e) {} }, 40); }
  }

  function pair() {
    var code = el("code").value.replace(/\s+/g, "");
    if (!code) { el("pairMsg").textContent = "Enter the 6-digit code shown on your iPhone."; return; }
    var xhr = new XMLHttpRequest();
    xhr.open("POST", "/api/pair");
    headers(xhr);
    xhr.setRequestHeader("X-Pairing-Code", code);
    xhr.onload = function () {
      var r = parse(xhr);
      if (xhr.status === 200 && r.token) {
        token = r.token;
        try { sessionStorage.setItem("ampToken", token); } catch (e) {}
        el("pairMsg").textContent = "";
        el("fatal").textContent = "";
        setPaired(true);
      } else {
        el("pairMsg").textContent = r.message || "Could not connect";
      }
    };
    xhr.onerror = function () { el("pairMsg").textContent = "The phone is not reachable. Is Wi-Fi Transfer still on?"; };
    xhr.send();
  }

  function parse(xhr) { try { return JSON.parse(xhr.responseText) || {}; } catch (e) { return {}; } }

  function add(files) {
    var addedAudio = false;
    for (var i = 0; i < files.length; i++) {
      var f = files[i];
      var item = { file: f, name: f.name, size: f.size, state: "queued", sent: 0, xhr: null, tries: 0 };
      if (AUDIO.indexOf(ext(f.name)) < 0) { item.state = "skipped"; item.msg = "Not a supported audio file"; }
      else if (f.size === 0) { item.state = "skipped"; item.msg = "Empty file"; }
      else { addedAudio = true; }
      items.push(item);
      row(item);
    }
    refresh();
    if (token && addedAudio) {
      if (!sending) start();
      else pump();
    }
  }

  function activeBatchCount() {
    return items.filter(function (it) { return it.state !== "skipped" && it.state !== "cancelled"; }).length;
  }

  function row(item) {
    var tr = document.createElement("tr");
    var name = document.createElement("td"); name.className = "name"; name.textContent = item.name;
    var size = document.createElement("td"); size.className = "size"; size.textContent = human(item.size);
    var state = document.createElement("td"); state.className = "state";
    var label = document.createElement("div"); var bar = document.createElement("div"); bar.className = "bar"; var fill = document.createElement("i"); bar.appendChild(fill);
    state.appendChild(label); state.appendChild(bar);
    var act = document.createElement("td"); act.className = "act";
    var x = document.createElement("button"); x.textContent = "×"; x.title = "Cancel or remove"; x.setAttribute("aria-label", "Cancel or remove " + item.name);
    x.onclick = function () { cancel(item); };
    act.appendChild(x);
    tr.appendChild(name); tr.appendChild(size); tr.appendChild(state); tr.appendChild(act);
    el("rows").appendChild(tr);
    item.ui = { tr: tr, label: label, fill: fill, x: x };
    paint(item);
  }

  var LABELS = { queued: ["Waiting", "muted"], checking: ["Checking", "muted"], sending: ["Sending", ""], saving: ["Saving on iPhone", ""],
    saved: ["Saved", "ok"], duplicate: ["Already on iPhone", "warn"], skipped: ["Skipped", "warn"], failed: ["Failed", "err"], cancelled: ["Cancelled", "muted"] };

  function paint(item) {
    var l = LABELS[item.state];
    var text = l[0];
    if (item.state === "sending") text += " " + Math.floor(100 * item.sent / Math.max(1, item.size)) + "%";
    if (item.msg && (item.state === "failed" || item.state === "skipped" || item.state === "duplicate")) text += " · " + item.msg;
    item.ui.label.textContent = text;
    item.ui.label.className = l[1];
    var pct = item.state === "saved" || item.state === "saving" ? 100 : Math.floor(100 * item.sent / Math.max(1, item.size));
    item.ui.fill.style.width = pct + "%";
  }

  function done(item) { return ["saved","duplicate","skipped","failed","cancelled"].indexOf(item.state) >= 0; }

  function refresh() {
    var total = 0, sent = 0, ok = 0, dup = 0, err = 0;
    items.forEach(function (it) {
      if (it.state === "skipped" || it.state === "cancelled") { if (it.state === "skipped") err++; return; }
      total += it.size; sent += (it.state === "saved" || it.state === "duplicate") ? it.size : it.sent;
      if (it.state === "saved") ok++; if (it.state === "duplicate") dup++; if (it.state === "failed") err++;
    });
    el("sumTotal").textContent = items.length + " file" + (items.length === 1 ? "" : "s");
    el("sumOk").textContent = ok ? ok + " saved" : "";
    el("sumDup").textContent = dup ? dup + " already on iPhone" : "";
    el("sumErr").textContent = err ? err + " not sent" : "";
    el("overall").style.width = (total ? Math.floor(100 * sent / total) : 0) + "%";
    var pending = items.some(function (it) { return it.state === "queued"; });
    el("startBtn").disabled = sending || !pending;
    el("cancelAll").disabled = !sending;
    el("clearBtn").disabled = sending;
    show("listCard", !!token && items.length > 0);
  }

  function start() { sending = true; pump(); refresh(); }

  function pump() {
    if (!sending) return;
    while (running < PARALLEL) {
      var next = items.find(function (it) { return it.state === "queued"; });
      if (!next) break;
      running++;
      check(next);
    }
    if (running === 0) { sending = false; refresh(); }
  }

  function finish(item, state, msg) {
    if (done(item)) return;
    item.state = state; item.msg = msg || item.msg; item.xhr = null;
    paint(item); running--; refresh(); pump();
  }

  function check(item) {
    item.state = "checking"; paint(item);
    var xhr = new XMLHttpRequest(); item.xhr = xhr;
    xhr.open("POST", "/api/check");
    headers(xhr);
    xhr.setRequestHeader("X-File-Name", encodeURIComponent(item.name));
    xhr.setRequestHeader("X-File-Size", String(item.size));
    xhr.setRequestHeader("X-Batch-Total", String(activeBatchCount()));
    xhr.onload = function () {
      var r = parse(xhr);
      if (xhr.status === 200 && r.status === "ok") { upload(item); }
      else if (xhr.status === 200 && r.status === "duplicate") { finish(item, "duplicate", r.message); }
      else if (xhr.status === 401) { lost(r.message); finish(item, "failed", r.message); }
      else { finish(item, "failed", r.message || ("Error " + xhr.status)); }
    };
    xhr.onerror = function () { finish(item, "failed", "The phone is not reachable"); };
    xhr.send();
  }

  function upload(item) {
    item.state = "sending"; item.sent = 0; paint(item);
    var xhr = new XMLHttpRequest(); item.xhr = xhr;
    xhr.open("POST", "/api/upload");
    headers(xhr);
    xhr.setRequestHeader("X-File-Name", encodeURIComponent(item.name));
    xhr.setRequestHeader("X-Batch-Total", String(activeBatchCount()));
    xhr.setRequestHeader("Content-Type", "application/octet-stream");
    xhr.upload.onprogress = function (e) { if (e.lengthComputable) { item.sent = e.loaded; paint(item); refresh(); } };
    xhr.upload.onload = function () { if (!done(item)) { item.state = "saving"; paint(item); } };
    xhr.onload = function () {
      var r = parse(xhr);
      if (xhr.status === 200 && r.status === "saved") { item.sent = item.size; finish(item, "saved"); }
      else if (xhr.status === 200 && r.status === "duplicate") { finish(item, "duplicate", r.message); }
      else if (xhr.status === 429 && item.tries < 5) { item.tries++; item.state = "queued"; item.xhr = null; running--; paint(item); setTimeout(pump, 600); }
      else if (xhr.status === 401) { lost(r.message); finish(item, "failed", r.message); }
      else { finish(item, "failed", r.message || ("Error " + xhr.status)); }
    };
    xhr.onerror = function () { finish(item, "failed", "Connection lost: is the phone still on this Wi-Fi?"); };
    xhr.onabort = function () { finish(item, "cancelled"); };
    xhr.send(item.file);
  }

  function cancel(item) {
    if (item.xhr) { item.xhr.abort(); return; }
    if (!done(item) && item.state === "queued") { item.state = "cancelled"; paint(item); refresh(); return; }
    if (done(item) && !sending) { item.ui.tr.remove(); items.splice(items.indexOf(item), 1); refresh(); }
  }

  function cancelAll() {
    sending = false;
    items.forEach(function (it) { if (it.state === "queued") { it.state = "cancelled"; paint(it); } });
    items.forEach(function (it) { if (it.xhr) it.xhr.abort(); });
    refresh();
  }

  function lost(message) {
    sending = false;
    token = null;
    try { sessionStorage.removeItem("ampToken"); } catch (e) {}
    setPaired(false);
    el("fatal").textContent = message || "This transfer session has ended. Start Wi-Fi Transfer on the phone again.";
  }

  function readEntries(entry, out, then) {
    if (entry.isFile) { entry.file(function (f) { out.push(f); then(); }, then); return; }
    if (!entry.isDirectory) { then(); return; }
    var reader = entry.createReader(), all = [];
    (function batch() {
      reader.readEntries(function (list) {
        if (!list.length) {
          var left = all.length; if (!left) { then(); return; }
          all.forEach(function (child) { readEntries(child, out, function () { if (--left === 0) then(); }); });
        } else { all = all.concat(Array.prototype.slice.call(list)); batch(); }
      }, then);
    })();
  }

  function setup() {
    readToken();
    setPaired(!!token);
    el("pairBtn").onclick = pair;
    el("code").addEventListener("input", function () {
      var digits = this.value.replace(/\D+/g, "").slice(0, 6);
      if (this.value !== digits) this.value = digits;
    });
    el("code").addEventListener("keydown", function (e) { if (e.key === "Enter") pair(); });
    el("pickFiles").onclick = function () { el("fileInput").click(); };
    el("fileInput").onchange = function () { add(this.files); this.value = ""; };
    var folder = el("folderInput");
    if ("webkitdirectory" in folder) {
      folder.webkitdirectory = true;
      show("pickFolder", true);
      el("pickFolder").onclick = function () { folder.click(); };
      folder.onchange = function () { add(this.files); this.value = ""; };
    }
    var drop = el("drop");
    ["dragenter", "dragover"].forEach(function (t) { drop.addEventListener(t, function (e) { e.preventDefault(); drop.classList.add("over"); }); });
    ["dragleave", "drop"].forEach(function (t) { drop.addEventListener(t, function (e) { e.preventDefault(); drop.classList.remove("over"); }); });
    drop.addEventListener("drop", function (e) {
      var dt = e.dataTransfer;
      var entries = dt.items && dt.items.length && dt.items[0].webkitGetAsEntry ? Array.prototype.map.call(dt.items, function (i) { return i.webkitGetAsEntry(); }).filter(Boolean) : null;
      if (!entries) { add(dt.files); return; }
      var out = [], left = entries.length;
      entries.forEach(function (en) { readEntries(en, out, function () { if (--left === 0) add(out); }); });
    });
    el("startBtn").onclick = start;
    el("cancelAll").onclick = cancelAll;
    el("clearBtn").onclick = function () { items = []; el("rows").textContent = ""; refresh(); };
    window.addEventListener("beforeunload", function (e) { if (sending) { e.preventDefault(); e.returnValue = ""; } });
    refresh();
  }
  setup();
})();
</script>
</body>
</html>
"""##
}
