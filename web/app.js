/* ==========================================================================
   WireGuard-Relay Web Control Panel — Frontend SPA (Zero External Dependencies)
   - Smooth HiDPI Canvas Spline Traffic Chart (Surge macOS style)
   - Interactive Zoom/Pan SVG Network Topology + Inspector (Ubiquiti UniFi style)
   - Pure-JS ISO/IEC 18004 SVG QR Code Generator (Offline Byte Mode v1–v15)
   - Full CRUD & Streaming Job Console for all wgr.sh features
   ========================================================================== */
(() => {
  "use strict";

  const ROUTE_TITLES = {
    dashboard: "实时概览",
    topology: "网络拓扑",
    nodes: "节点管理",
    chains: "链路编排",
    forwards: "端口转发",
    exports: "客户端导出",
    deploy: "部署与防火墙",
    diagnostics: "链路实测诊断",
    bbr: "BBR 智能调优",
    settings: "系统与安全",
  };

  const MODE_LABELS = { local: "本机", ssh: "SSH", agent: "被控端", manual: "手动" };
  const HOP_LABELS = {
    "wg-tcp": "WG-TCP 伪装",
    wg: "WireGuard",
    "direct-lan": "IX 内网直转",
    direct: "iptables 直转",
  };
  const HOP_COLORS = {
    "wg-tcp": "#7c3aed",
    wg: "#0fb872",
    "direct-lan": "#e5930b",
    direct: "#0891b2",
  };

  const APP = {
    csrf: "",
    demo: false,
    tls: false,
    version: "1.6.0",
    route: "dashboard",
    state: null,
    telemetry: null,
    exports: null,
    jobs: [],
    activeJobId: null,
    activeJob: null,
    chartWindow: 600,
    chartScope: "all",
    exportTab: "cards",
    topoTransform: { x: 0, y: 0, k: 1 },
    topoSelected: null,
    topoInited: false,
    pollTimer: null,
    jobTimer: null,
    drawerOpen: false,
    theme: localStorage.getItem("wgr-theme") || "light",
  };

  const $ = (sel, root = document) => root.querySelector(sel);
  const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

  function esc(s) {
    return String(s ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function fmtBytes(b) {
    let v = Number(b || 0);
    const units = ["B", "KB", "MB", "GB", "TB"];
    let i = 0;
    while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
    return i === 0 ? `${Math.round(v)} ${units[i]}` : `${v.toFixed(v >= 100 ? 1 : 2)} ${units[i]}`;
  }

  function fmtBps(bps) {
    let v = Number(bps || 0);
    const units = ["bps", "Kbps", "Mbps", "Gbps"];
    let i = 0;
    while (v >= 1000 && i < units.length - 1) { v /= 1000; i++; }
    return i === 0 ? `${Math.round(v)} ${units[i]}` : `${v.toFixed(v >= 100 ? 0 : 1)} ${units[i]}`;
  }

  function fmtUptime(sec) {
    const s = Number(sec || 0);
    if (s <= 0) return "-";
    if (s >= 86400) return `${Math.floor(s / 86400)}天 ${Math.floor((s % 86400) / 3600)}时`;
    if (s >= 3600) return `${Math.floor(s / 3600)}时 ${Math.floor((s % 3600) / 60)}分`;
    return `${Math.floor(s / 60)}分`;
  }

  function fmtAgo(sec) {
    if (sec === null || sec === undefined || sec < 0) return "从未";
    if (sec < 60) return `${sec}秒前`;
    if (sec < 3600) return `${Math.floor(sec / 60)}分前`;
    if (sec < 86400) return `${Math.floor(sec / 3600)}时前`;
    return `${Math.floor(sec / 86400)}天前`;
  }

  function fmtTime(ts) {
    const d = new Date(ts * 1000);
    return d.toTimeString().slice(0, 8);
  }

  function rttPill(ms) {
    if (ms === null || ms === undefined || ms < 0) return `<span class="pill neutral num">--</span>`;
    const cls = ms < 60 ? "green" : ms < 150 ? "amber" : "red";
    return `<span class="pill ${cls} num">${ms} ms</span>`;
  }

  function toast(msg, type = "ok") {
    const stack = $("#toast-stack");
    const el = document.createElement("div");
    el.className = `toast ${type}`;
    el.textContent = msg;
    stack.appendChild(el);
    setTimeout(() => {
      el.style.opacity = "0";
      el.style.transform = "translateY(6px)";
      el.style.transition = "all .18s ease";
      setTimeout(() => el.remove(), 200);
    }, 3200);
  }

  async function copyText(text, label = "已复制到剪贴板") {
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(text);
      } else {
        const ta = document.createElement("textarea");
        ta.value = text;
        ta.style.position = "fixed";
        ta.style.opacity = "0";
        document.body.appendChild(ta);
        ta.select();
        document.execCommand("copy");
        ta.remove();
      }
      toast(label, "ok");
    } catch {
      toast("复制失败，请手动选中复制", "err");
    }
  }

  function downloadText(filename, text) {
    const blob = new Blob([text], { type: "text/plain;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }

  // ========================================================================
  //  Pure-JS ISO/IEC 18004 QR Code Generator (Byte Mode, ECC L, Ver 1-15)
  // ========================================================================
  const QR = (() => {
    const EXP = new Uint8Array(512);
    const LOG = new Uint8Array(256);
    for (let i = 0, x = 1; i < 255; i++) {
      EXP[i] = x;
      LOG[x] = i;
      x = (x << 1) ^ (x & 0x80 ? 0x11d : 0);
    }
    for (let i = 255; i < 512; i++) EXP[i] = EXP[i - 255];

    function gfMul(a, b) { return a && b ? EXP[LOG[a] + LOG[b]] : 0; }
    function rsGen(deg) {
      let poly = [1];
      for (let i = 0; i < deg; i++) {
        const next = new Array(poly.length + 1).fill(0);
        for (let j = 0; j < poly.length; j++) {
          next[j] ^= poly[j];
          next[j + 1] ^= gfMul(poly[j], EXP[i]);
        }
        poly = next;
      }
      return poly;
    }
    function rsEncode(data, ecLen) {
      const gen = rsGen(ecLen);
      const res = new Uint8Array(ecLen);
      for (let i = 0; i < data.length; i++) {
        const factor = data[i] ^ res[0];
        res.copyWithin(0, 1);
        res[ecLen - 1] = 0;
        for (let j = 0; j < ecLen; j++) res[j] ^= gfMul(gen[j + 1], factor);
      }
      return res;
    }

    // [totalDataCw, [[count, dataCw, ecCw], ...]] for Level L, Versions 1..15
    const SPECS = [
      null,
      [19, [[1, 19, 7]]],
      [34, [[1, 34, 10]]],
      [55, [[1, 55, 15]]],
      [80, [[1, 80, 20]]],
      [108, [[1, 108, 26]]],
      [136, [[2, 68, 18]]],
      [156, [[2, 78, 20]]],
      [194, [[2, 97, 24]]],
      [232, [[2, 116, 30]]],
      [274, [[2, 68, 18], [2, 69, 18]]],
      [324, [[4, 81, 20]]],
      [370, [[2, 92, 24], [2, 93, 24]]],
      [428, [[4, 107, 26]]],
      [461, [[3, 115, 30], [1, 116, 30]]],
      [523, [[5, 87, 22], [1, 88, 22]]],
    ];
    const ALIGN = [
      [], [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34],
      [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50],
      [6, 30, 54], [6, 32, 58], [6, 34, 62], [6, 26, 46, 66], [6, 26, 48, 70],
    ];

    function bchFormat(data5) {
      let d = data5 << 10;
      for (let i = 4; i >= 0; i--) if (d & (1 << (i + 10))) d ^= 0x537 << i;
      return ((data5 << 10) | d) ^ 0x5412;
    }
    function bchVersion(ver) {
      let d = ver << 12;
      for (let i = 5; i >= 0; i--) if (d & (1 << (i + 12))) d ^= 0x1f25 << i;
      return (ver << 12) | d;
    }

    function encode(text) {
      const bytes = new TextEncoder().encode(text);
      let ver = 0;
      for (let v = 1; v < SPECS.length; v++) {
        const hdrBits = 4 + (v < 10 ? 8 : 16);
        const capBytes = Math.floor((SPECS[v][0] * 8 - hdrBits) / 8);
        if (bytes.length <= capBytes) { ver = v; break; }
      }
      if (!ver) return null;

      const [totalData, blocksDef] = SPECS[ver];
      const bits = [];
      const push = (val, len) => { for (let i = len - 1; i >= 0; i--) bits.push((val >> i) & 1); };
      push(0b0100, 4); // Byte mode
      push(bytes.length, ver < 10 ? 8 : 16);
      for (const b of bytes) push(b, 8);
      const maxBits = totalData * 8;
      for (let i = 0; i < 4 && bits.length < maxBits; i++) bits.push(0);
      while (bits.length % 8) bits.push(0);
      const pads = [0xec, 0x11];
      let pi = 0;
      while (bits.length < maxBits) { push(pads[pi++ & 1], 8); }

      const dataCw = new Uint8Array(totalData);
      for (let i = 0; i < totalData; i++) {
        let b = 0;
        for (let k = 0; k < 8; k++) b = (b << 1) | bits[i * 8 + k];
        dataCw[i] = b;
      }

      const dataBlocks = [];
      const eccBlocks = [];
      let off = 0;
      for (const [cnt, dcw, ecw] of blocksDef) {
        for (let c = 0; c < cnt; c++) {
          const blk = dataCw.slice(off, off + dcw);
          off += dcw;
          dataBlocks.push(blk);
          eccBlocks.push(rsEncode(blk, ecw));
        }
      }

      const finalCw = [];
      const maxD = Math.max(...dataBlocks.map((b) => b.length));
      for (let i = 0; i < maxD; i++) for (const b of dataBlocks) if (i < b.length) finalCw.push(b[i]);
      const maxE = eccBlocks[0].length;
      for (let i = 0; i < maxE; i++) for (const b of eccBlocks) if (i < b.length) finalCw.push(b[i]);

      const size = ver * 4 + 17;
      const mat = Array.from({ length: size }, () => new Int8Array(size));
      const fn = Array.from({ length: size }, () => new Uint8Array(size));

      const setFn = (r, c, v) => { if (r >= 0 && c >= 0 && r < size && c < size) { mat[r][c] = v ? 1 : 0; fn[r][c] = 1; } };
      const finder = (r0, c0) => {
        for (let dr = -1; dr <= 7; dr++) {
          for (let dc = -1; dc <= 7; dc++) {
            const inside = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
            const dark = inside && (dr === 0 || dr === 6 || dc === 0 || dc === 6 || (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4));
            setFn(r0 + dr, c0 + dc, dark ? 1 : 0);
          }
        }
      };
      finder(0, 0);
      finder(0, size - 7);
      finder(size - 7, 0);

      for (let i = 8; i < size - 8; i++) {
        setFn(6, i, (i & 1) ^ 1);
        setFn(i, 6, (i & 1) ^ 1);
      }

      const ap = ALIGN[ver];
      for (const r of ap) {
        for (const c of ap) {
          if (fn[r][c]) continue;
          for (let dr = -2; dr <= 2; dr++) {
            for (let dc = -2; dc <= 2; dc++) {
              setFn(r + dr, c + dc, Math.max(Math.abs(dr), Math.abs(dc)) !== 1 ? 1 : 0);
            }
          }
        }
      }

      // Reserve format areas
      for (let i = 0; i <= 8; i++) {
        if (!fn[8][i]) setFn(8, i, 0);
        if (!fn[i][8]) setFn(i, 8, 0);
      }
      for (let i = size - 8; i < size; i++) {
        setFn(8, i, 0);
        setFn(i, 8, 0);
      }
      setFn(size - 8, 8, 1);

      if (ver >= 7) {
        const vb = bchVersion(ver);
        for (let i = 0; i < 18; i++) {
          const bit = (vb >> i) & 1;
          const a = Math.floor(i / 3);
          const b = size - 11 + (i % 3);
          setFn(a, b, bit);
          setFn(b, a, bit);
        }
      }

      // Place data bits
      let bitIdx = 0;
      const totalBits = finalCw.length * 8;
      let upward = true;
      for (let right = size - 1; right >= 1; right -= 2) {
        if (right === 6) right = 5;
        for (let step = 0; step < size; step++) {
          const r = upward ? size - 1 - step : step;
          for (let dx = 0; dx < 2; dx++) {
            const c = right - dx;
            if (fn[r][c]) continue;
            const bit = bitIdx < totalBits ? (finalCw[bitIdx >> 3] >> (7 - (bitIdx & 7))) & 1 : 0;
            mat[r][c] = bit;
            bitIdx++;
          }
        }
        upward = !upward;
      }

      const maskCond = [
        (r, c) => (r + c) % 2 === 0,
        (r) => r % 2 === 0,
        (_, c) => c % 3 === 0,
        (r, c) => (r + c) % 3 === 0,
        (r, c) => (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0,
        (r, c) => ((r * c) % 2) + ((r * c) % 3) === 0,
        (r, c) => (((r * c) % 2) + ((r * c) % 3)) % 2 === 0,
        (r, c) => (((r + c) % 2) + ((r * c) % 3)) % 2 === 0,
      ];

      function applyFormat(m, mask) {
        const fmt = bchFormat((0b01 << 3) | mask); // ECC Level L = 01
        for (let i = 0; i <= 5; i++) m[8][i] = (fmt >> (14 - i)) & 1;
        m[8][7] = (fmt >> 8) & 1;
        m[8][8] = (fmt >> 7) & 1;
        m[7][8] = (fmt >> 6) & 1;
        for (let i = 0; i <= 5; i++) m[5 - i][8] = (fmt >> (5 - i)) & 1;
        for (let i = 0; i < 8; i++) m[8][size - 1 - i] = (fmt >> i) & 1;
        for (let i = 0; i < 7; i++) m[size - 7 + i][8] = (fmt >> (14 - i)) & 1;
      }

      let bestMask = 0;
      let bestScore = Infinity;
      let bestMat = null;
      for (let mk = 0; mk < 8; mk++) {
        const cand = mat.map((row) => Int8Array.from(row));
        let dark = 0;
        for (let r = 0; r < size; r++) {
          for (let c = 0; c < size; c++) {
            if (!fn[r][c] && maskCond[mk](r, c)) cand[r][c] ^= 1;
            if (cand[r][c]) dark++;
          }
        }
        applyFormat(cand, mk);
        // Compact penalty evaluation (runs + 2x2 blocks + balance)
        let score = Math.abs(Math.round((dark * 100) / (size * size)) - 50) * 2;
        for (let r = 0; r < size; r++) {
          let runR = 1, runC = 1;
          for (let c = 1; c < size; c++) {
            if (cand[r][c] === cand[r][c - 1]) { runR++; if (runR === 5) score += 3; else if (runR > 5) score += 1; } else runR = 1;
            if (cand[c][r] === cand[c - 1][r]) { runC++; if (runC === 5) score += 3; else if (runC > 5) score += 1; } else runC = 1;
          }
        }
        for (let r = 0; r < size - 1; r++) {
          for (let c = 0; c < size - 1; c++) {
            const v = cand[r][c];
            if (v === cand[r][c + 1] && v === cand[r + 1][c] && v === cand[r + 1][c + 1]) score += 3;
          }
        }
        if (score < bestScore) { bestScore = score; bestMask = mk; bestMat = cand; }
      }
      return { size, modules: bestMat, mask: bestMask };
    }

    function toSVG(text) {
      const q = encode(text);
      if (!q) return `<div class="muted" style="padding:20px;font-size:12px;">内容过长无法生成二维码</div>`;
      const pad = 3;
      const dim = q.size + pad * 2;
      let d = "";
      for (let r = 0; r < q.size; r++) {
        for (let c = 0; c < q.size; c++) {
          if (q.modules[r][c]) d += `M${c + pad},${r + pad}h1v1h-1z`;
        }
      }
      return `<svg viewBox="0 0 ${dim} ${dim}" xmlns="http://www.w3.org/2000/svg" shape-rendering="crispEdges"><rect width="${dim}" height="${dim}" fill="#fff"/><path d="${d}" fill="#0f172a"/></svg>`;
    }

    return { toSVG };
  })();

  // ========================================================================
  //  API Client
  // ========================================================================
  async function api(method, path, body = null) {
    const headers = { Accept: "application/json" };
    if (body !== null) headers["Content-Type"] = "application/json";
    if (method !== "GET" && APP.csrf) headers["X-WGR-CSRF"] = APP.csrf;
    const res = await fetch(path, {
      method,
      headers,
      body: body !== null ? JSON.stringify(body) : undefined,
      credentials: "same-origin",
    });
    const data = await res.json().catch(() => ({}));
    if (res.status === 401 && path !== "/api/auth/login") {
      showLogin();
      throw new Error(data.error || "会话已过期，请重新登录");
    }
    if (!res.ok) throw new Error(data.error || `请求失败 (${res.status})`);
    return data;
  }

  // ========================================================================
  //  Theme & Shell Controls
  // ========================================================================
  function applyTheme(theme) {
    APP.theme = theme;
    document.documentElement.setAttribute("data-theme", theme);
    localStorage.setItem("wgr-theme", theme);
    const icon = $("#theme-icon");
    if (icon) {
      icon.innerHTML = theme === "dark"
        ? `<circle cx="12" cy="12" r="5"/><line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/><line x1="4.22" y1="4.22" x2="5.64" y2="5.64"/><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"/><line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/><line x1="4.22" y1="19.78" x2="5.64" y2="18.36"/><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"/>`
        : `<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/>`;
    }
    if (APP.route === "dashboard") drawTrafficChart();
    if (APP.route === "topology") renderTopology();
  }

  function showLogin() {
    stopPolling();
    $("#app-shell").classList.add("hidden");
    $("#login-shell").classList.remove("hidden");
    $("#login-ver").textContent = `WireGuard-Relay v${APP.version}`;
    $("#login-tls").textContent = APP.tls ? "HTTPS TLS 加密保护" : "本地安全通道";
    $("#login-demo-hint").classList.toggle("hidden", !APP.demo);
    $("#login-error").classList.add("hidden");
    setTimeout(() => $("#login-password").focus(), 40);
  }

  function showApp() {
    $("#login-shell").classList.add("hidden");
    $("#app-shell").classList.remove("hidden");
    $("#demo-chip").classList.toggle("hidden", !APP.demo);
    startPolling();
  }

  function openDrawer(title, bodyHtml, footHtml = "") {
    $("#drawer-title").textContent = title;
    $("#drawer-body").innerHTML = bodyHtml;
    $("#drawer-foot").innerHTML = footHtml;
    $("#drawer-backdrop").classList.add("open");
    $("#drawer").classList.add("open");
    $("#drawer").setAttribute("aria-hidden", "false");
    APP.drawerOpen = true;
  }

  function closeDrawer() {
    $("#drawer-backdrop").classList.remove("open");
    $("#drawer").classList.remove("open");
    $("#drawer").setAttribute("aria-hidden", "true");
    APP.drawerOpen = false;
  }

  // ========================================================================
  //  Data Synchronization & Polling
  // ========================================================================
  async function refreshAll(renderNow = true) {
    try {
      const [st, tel] = await Promise.all([
        api("GET", "/api/state"),
        api("GET", `/api/telemetry?window=${APP.chartWindow}&scope=${encodeURIComponent(APP.chartScope)}`),
      ]);
      APP.state = st;
      APP.telemetry = tel;
      updateChrome();
      if (renderNow) renderCurrentView();
    } catch (e) {
      if (e.message && !e.message.includes("会话已过期")) {
        console.warn("refresh failed:", e);
      }
    }
  }

  async function pollTelemetryOnly() {
    try {
      const tel = await api("GET", `/api/telemetry?window=${APP.chartWindow}&scope=${encodeURIComponent(APP.chartScope)}`);
      APP.telemetry = tel;
      updateTopSpeed();
      if (APP.route === "dashboard") {
        patchDashboardLive();
      } else if (APP.route === "topology") {
        renderTopology();
      } else if (APP.route === "forwards" && !APP.drawerOpen) {
        renderForwards();
      } else if (APP.route === "chains" && !APP.drawerOpen) {
        renderChains();
      }
    } catch {
      // silent during background poll
    }
  }

  function startPolling() {
    stopPolling();
    refreshAll(true);
    APP.pollTimer = setInterval(pollTelemetryOnly, 2500);
  }

  function stopPolling() {
    if (APP.pollTimer) { clearInterval(APP.pollTimer); APP.pollTimer = null; }
    if (APP.jobTimer) { clearInterval(APP.jobTimer); APP.jobTimer = null; }
  }

  function updateChrome() {
    const st = APP.state;
    if (!st) return;
    $("#ctl-host").textContent = st.hostname || "controller";
    $("#ctl-ver").textContent = `v${st.version}`;
    $("#badge-nodes").textContent = st.nodes.length;
    $("#badge-chains").textContent = st.chains.length;
    $("#badge-forwards").textContent = st.forwards.length;
    $("#badge-dirty").classList.toggle("hidden", !st.dirty);
    $("#topbar-dirty").classList.toggle("hidden", !st.dirty);
    updateTopSpeed();
  }

  function updateTopSpeed() {
    const sum = APP.telemetry?.latest?.summary;
    if (!sum) return;
    $("#top-up").textContent = fmtBps(sum.up_bps);
    $("#top-dn").textContent = fmtBps(sum.dn_bps);
  }

  function navigate(route) {
    if (!ROUTE_TITLES[route]) route = "dashboard";
    APP.route = route;
    $("#page-title").textContent = ROUTE_TITLES[route];
    $$(".nav-item").forEach((b) => b.classList.toggle("active", b.dataset.route === route));
    renderCurrentView();
    if (route === "exports") loadExports();
    if (route === "deploy" || route === "diagnostics" || route === "bbr") loadJobsList();
  }

  function renderCurrentView() {
    if (!APP.state) {
      $("#view-root").innerHTML = `<div class="card"><div class="empty-state"><h4>正在加载控制面板数据…</h4></div></div>`;
      return;
    }
    switch (APP.route) {
      case "dashboard": renderDashboard(); break;
      case "topology": renderTopologyPage(); break;
      case "nodes": renderNodes(); break;
      case "chains": renderChains(); break;
      case "forwards": renderForwards(); break;
      case "exports": renderExports(); break;
      case "deploy": renderDeploy(); break;
      case "diagnostics": renderDiagnostics(); break;
      case "bbr": renderBBR(); break;
      case "settings": renderSettings(); break;
    }
  }

  // ========================================================================
  //  VIEW 1: Dashboard (Surge macOS Live Traffic + UniFi Telemetry)
  // ========================================================================
  function renderDashboard() {
    const st = APP.state;
    const latest = APP.telemetry?.latest || {};
    const sum = latest.summary || {
      nodes_total: st.nodes.length, nodes_online: 0,
      chains_total: st.chains.length, chains_healthy: 0,
      tunnels_total: 0, tunnels_up: 0,
      up_bps: 0, dn_bps: 0, up_bytes: 0, dn_bytes: 0,
    };

    const scopeOptions = [
      `<option value="all"${APP.chartScope === "all" ? " selected" : ""}>全网聚合流量</option>`,
      ...st.chains.map((c) => `<option value="chain:${esc(c.name)}"${APP.chartScope === `chain:${c.name}` ? " selected" : ""}>链路 · ${esc(c.label)}</option>`),
    ].join("");

    $("#view-root").innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px;">
        <div class="kpi-card">
          <div class="kpi-top">
            <span>在线节点</span>
            <span class="kpi-icon emerald"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="4" width="20" height="6" rx="2"/><rect x="2" y="14" width="20" height="6" rx="2"/></svg></span>
          </div>
          <div class="kpi-val num" id="kpi-nodes">${sum.nodes_online} <small>/ ${sum.nodes_total}</small></div>
          <div class="kpi-foot"><span>骨干隧道活跃</span><span class="num" id="kpi-tunnels">${sum.tunnels_up} / ${sum.tunnels_total}</span></div>
        </div>

        <div class="kpi-card">
          <div class="kpi-top">
            <span>健康链路</span>
            <span class="kpi-icon violet"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/></svg></span>
          </div>
          <div class="kpi-val num" id="kpi-chains">${sum.chains_healthy} <small>/ ${sum.chains_total}</small></div>
          <div class="kpi-foot"><span>普通端口转发</span><span class="num">${st.forwards.length} 条</span></div>
        </div>

        <div class="kpi-card">
          <div class="kpi-top">
            <span>实时下行吞吐</span>
            <span class="kpi-icon emerald"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><path d="M12 5v14M19 12l-7 7-7-7"/></svg></span>
          </div>
          <div class="kpi-val num" style="color:var(--accent-emerald);" id="kpi-dn">${fmtBps(sum.dn_bps)}</div>
          <div class="kpi-foot"><span>实时上行</span><span class="num" style="color:var(--accent-blue);font-weight:600;" id="kpi-up">↑ ${fmtBps(sum.up_bps)}</span></div>
        </div>

        <div class="kpi-card">
          <div class="kpi-top">
            <span>累计转发流量</span>
            <span class="kpi-icon blue"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M3 3v18h18"/><path d="M18 17V9M13 17V5M8 17v-3"/></svg></span>
          </div>
          <div class="kpi-val num" id="kpi-total">${fmtBytes((sum.up_bytes || 0) + (sum.dn_bytes || 0))}</div>
          <div class="kpi-foot num"><span id="kpi-tot-up">↑ ${fmtBytes(sum.up_bytes)}</span><span id="kpi-tot-dn">↓ ${fmtBytes(sum.dn_bytes)}</span></div>
        </div>
      </div>

      <div class="grid grid-main" style="margin-bottom:16px;">
        <!-- Hero Bandwidth Chart -->
        <div class="card">
          <div class="card-head">
            <div>
              <h2 class="card-title">实时吞吐波形 <span class="card-sub" id="chart-live-readout"></span></h2>
            </div>
            <div style="display:flex;align-items:center;gap:10px;flex-wrap:wrap;">
              <select id="chart-scope" style="width:auto;height:30px;font-size:12px;padding:0 10px;">${scopeOptions}</select>
              <div class="segmented" id="chart-window">
                <button data-win="60" class="${APP.chartWindow === 60 ? "active" : ""}">1分</button>
                <button data-win="600" class="${APP.chartWindow === 600 ? "active" : ""}">10分</button>
                <button data-win="3600" class="${APP.chartWindow === 3600 ? "active" : ""}">1时</button>
              </div>
            </div>
          </div>
          <div class="card-body" style="padding-top:12px;">
            <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:6px;">
              <div class="chart-legend">
                <span><i class="legend-dot" style="background:var(--accent-emerald);"></i>下行速率 (RX)</span>
                <span><i class="legend-dot" style="background:var(--accent-blue);"></i>上行速率 (TX)</span>
              </div>
              <span class="muted num" style="font-size:11.5px;" id="chart-peak">峰值 --</span>
            </div>
            <div class="chart-stage">
              <canvas id="traffic-canvas" class="chart-canvas"></canvas>
              <div id="chart-tooltip" class="chart-tooltip"></div>
            </div>
          </div>
        </div>

        <!-- Backbone Tunnels Live Panel -->
        <div class="card">
          <div class="card-head">
            <h2 class="card-title">骨干加密隧道 <span class="card-sub">WireGuard / WG-TCP</span></h2>
            <button class="btn btn-ghost btn-sm" id="dash-go-topo">拓扑视图 →</button>
          </div>
          <div id="dash-tunnels" class="card-body" style="padding:10px 16px;"></div>
        </div>
      </div>

      <!-- Active Chains Telemetry Table -->
      <div class="card" style="margin-bottom:16px;">
        <div class="card-head">
          <h2 class="card-title">转发链路实时监控</h2>
          <div style="display:flex;gap:8px;">
            <button class="btn btn-sm" id="dash-run-test">一键链路实测</button>
            <button class="btn btn-primary btn-sm" id="dash-add-chain">+ 新建链路</button>
          </div>
        </div>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr>
                <th>链路名称</th>
                <th>协议</th>
                <th>转发通路与实时延迟</th>
                <th>实时速率</th>
                <th>累计流量</th>
                <th>出口 / 客户端</th>
              </tr>
            </thead>
            <tbody id="dash-chains-body"></tbody>
          </table>
        </div>
      </div>

      <!-- Node Hardware Health -->
      <div class="card">
        <div class="card-head">
          <h2 class="card-title">节点健康与内核状态</h2>
          <button class="btn btn-ghost btn-sm" id="dash-go-nodes">管理节点 →</button>
        </div>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr>
                <th>节点</th>
                <th>状态</th>
                <th>运行时间</th>
                <th>负载</th>
                <th>内存</th>
                <th>BBR / 队列</th>
                <th>运行组件</th>
              </tr>
            </thead>
            <tbody id="dash-nodes-body"></tbody>
          </table>
        </div>
      </div>
    `;

    $("#chart-scope").addEventListener("change", (e) => {
      APP.chartScope = e.target.value;
      pollTelemetryOnly();
    });
    $$("#chart-window button").forEach((btn) => {
      btn.addEventListener("click", () => {
        APP.chartWindow = Number(btn.dataset.win);
        $$("#chart-window button").forEach((b) => b.classList.toggle("active", b === btn));
        pollTelemetryOnly();
      });
    });
    $("#dash-go-topo").addEventListener("click", () => navigate("topology"));
    $("#dash-go-nodes").addEventListener("click", () => navigate("nodes"));
    $("#dash-add-chain").addEventListener("click", () => openChainDrawer());
    $("#dash-run-test").addEventListener("click", () => { navigate("diagnostics"); runJob("test", {}); });

    bindChartHover();
    patchDashboardLive();
  }

  function patchDashboardLive() {
    const st = APP.state;
    const latest = APP.telemetry?.latest;
    if (!st || !latest) return;
    const sum = latest.summary || {};

    const setTxt = (id, html, isHtml = false) => {
      const el = document.getElementById(id);
      if (el) { if (isHtml) el.innerHTML = html; else el.textContent = html; }
    };
    setTxt("kpi-nodes", `${sum.nodes_online ?? 0} <small>/ ${sum.nodes_total ?? st.nodes.length}</small>`, true);
    setTxt("kpi-tunnels", `${sum.tunnels_up ?? 0} / ${sum.tunnels_total ?? 0}`);
    setTxt("kpi-chains", `${sum.chains_healthy ?? 0} <small>/ ${sum.chains_total ?? st.chains.length}</small>`, true);
    setTxt("kpi-dn", fmtBps(sum.dn_bps));
    setTxt("kpi-up", `↑ ${fmtBps(sum.up_bps)}`);
    setTxt("kpi-total", fmtBytes((sum.up_bytes || 0) + (sum.dn_bytes || 0)));
    setTxt("kpi-tot-up", `↑ ${fmtBytes(sum.up_bytes)}`);
    setTxt("kpi-tot-dn", `↓ ${fmtBytes(sum.dn_bytes)}`);

    // Backbone tunnels
    const tBox = $("#dash-tunnels");
    if (tBox) {
      const tunnels = latest.tunnels || [];
      if (!tunnels.length) {
        tBox.innerHTML = `<div class="empty-state" style="padding:32px 12px;"><p>当前拓扑未配置 WireGuard 骨干隧道</p></div>`;
      } else {
        tBox.innerHTML = tunnels.map((t) => {
          const dotCls = t.state === "good" ? "green pulse" : t.state === "stale" ? "amber" : "red";
          const protoBadge = t.proto === "wg-tcp"
            ? `<span class="pill violet">WG-TCP</span>`
            : `<span class="pill green">WG</span>`;
          return `
            <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;padding:11px 4px;border-bottom:1px solid var(--border-hairline);">
              <div style="min-width:0;">
                <div style="display:flex;align-items:center;gap:8px;">
                  <span class="dot ${dotCls}"></span>
                  <strong class="mono">${esc(t.a)} ⇄ ${esc(t.b)}</strong>
                  ${protoBadge}
                </div>
                <div class="muted num" style="font-size:11.5px;margin-top:3px;">
                  握手 ${fmtAgo(t.handshake_ago)} · ↑ ${fmtBytes(t.tx_bytes)} / ↓ ${fmtBytes(t.rx_bytes)}
                </div>
              </div>
              <div style="text-align:right;flex-shrink:0;">
                <div>${rttPill(t.rtt_ms)}</div>
                <div class="num muted" style="font-size:11px;margin-top:3px;">↓ ${fmtBps(t.dn_bps)}</div>
              </div>
            </div>
          `;
        }).join("");
      }
    }

    // Chains table
    const cBody = $("#dash-chains-body");
    if (cBody) {
      if (!st.chains.length) {
        cBody.innerHTML = `<tr><td colspan="6"><div class="empty-state"><h4>尚无转发链路</h4><p>前往「链路编排」创建您的第一条多机中转链路</p></div></td></tr>`;
      } else {
        cBody.innerHTML = st.chains.map((c) => {
          const ct = latest.chains?.[c.name] || {};
          const svcColor = { snell: "blue", ss: "cyan", wg: "green", wgtcp: "violet" }[c.svc] || "neutral";
          let ribbon = `<div class="path-ribbon">`;
          c.nodes.forEach((nn, idx) => {
            ribbon += `<span class="path-node">${esc(nn)}</span>`;
            if (idx < c.hops.length) {
              const ht = c.hops[idx];
              const hStat = ct.hops?.[idx];
              const rttTxt = hStat && hStat.rtt_ms >= 0 ? ` ${hStat.rtt_ms}ms` : "";
              ribbon += `<span class="path-hop ${esc(ht)} num">${esc(HOP_LABELS[ht] || ht)}${rttTxt} →</span>`;
            }
          });
          ribbon += `</div>`;

          let cliHtml = "";
          if (c.error) {
            cliHtml = `<span class="pill red">配置错误</span>`;
          } else if (c.svc === "wg" || c.svc === "wgtcp") {
            const cls = ct.clients || [];
            cliHtml = cls.map((cl) => {
              const d = cl.state === "good" ? "green" : cl.state === "stale" ? "amber" : "gray";
              return `<span class="pill neutral" style="margin:2px 4px 2px 0;"><span class="dot ${d}"></span>${esc(cl.name)}</span>`;
            }).join("") || `<span class="muted">无客户端</span>`;
          } else {
            const ok = ct.exit_svc_state === "up";
            cliHtml = `<span class="pill ${ok ? "green" : "red"}"><span class="dot ${ok ? "green" : "red"}"></span>${ok ? "服务运行中" : "未运行"}</span>`;
          }

          return `
            <tr>
              <td>
                <div style="font-weight:650;">${esc(c.label)}</div>
                <div class="mono muted" style="font-size:11.5px;">${esc(c.effective_host)}:${esc(c.effective_port)}</div>
              </td>
              <td><span class="pill ${svcColor}">${esc(c.svc_label)}</span></td>
              <td>${ribbon}</td>
              <td class="num">
                <div style="color:var(--accent-emerald);font-weight:600;">↓ ${fmtBps(ct.dn_bps)}</div>
                <div style="color:var(--accent-blue);font-size:11.5px;">↑ ${fmtBps(ct.up_bps)}</div>
              </td>
              <td class="num">
                <div>↓ ${fmtBytes(ct.dn_bytes)}</div>
                <div class="muted" style="font-size:11.5px;">↑ ${fmtBytes(ct.up_bytes)}</div>
              </td>
              <td>${cliHtml}</td>
            </tr>
          `;
        }).join("");
      }
    }

    // Nodes table
    const nBody = $("#dash-nodes-body");
    if (nBody) {
      nBody.innerHTML = st.nodes.map((n) => {
        const nt = latest.nodes?.[n.name] || { status: "offline" };
        const stPill = nt.status === "online"
          ? `<span class="pill green"><span class="dot green pulse"></span>在线</span>`
          : nt.status === "manual"
            ? `<span class="pill amber"><span class="dot amber"></span>手动</span>`
            : `<span class="pill red"><span class="dot red"></span>离线</span>`;
        const memPct = Number(nt.mem || 0);
        const memCls = memPct > 85 ? "danger" : memPct > 70 ? "warn" : "";
        const bbr = nt.bbr || {};
        const bbrHtml = bbr.cca
          ? `<span class="pill blue mono">${esc(bbr.cca)}</span> <span class="pill neutral mono">${esc(bbr.qdisc || "-")}</span>`
          : `<span class="muted">-</span>`;
        const comps = (nt.components || []).map((cp) => {
          const ok = cp.state === "up";
          return `<span class="pill ${ok ? (cp.id === "pt" ? "violet" : "green") : "red"}" style="margin:2px 4px 2px 0;">${esc(cp.label)}</span>`;
        }).join("") || `<span class="muted">${esc(nt.reason || "未部署")}</span>`;
        return `
          <tr>
            <td><strong>${esc(n.name)}</strong> <span class="muted mono" style="font-size:11.5px;">#${n.id}</span></td>
            <td>${stPill}</td>
            <td class="num">${fmtUptime(nt.uptime)}</td>
            <td class="num">${nt.status === "online" ? Number(nt.load || 0).toFixed(2) : "-"}</td>
            <td class="num">
              ${nt.status === "online" ? `<span class="meter-bar"><span class="meter-fill ${memCls}" style="width:${memPct}%;"></span></span> <span style="margin-left:6px;">${memPct}%</span>` : "-"}
            </td>
            <td>${bbrHtml}</td>
            <td>${comps}</td>
          </tr>
        `;
      }).join("");
    }

    drawTrafficChart();
  }

  // ---- HiDPI Smooth Spline Traffic Chart ----
  let chartHoverX = null;

  function bindChartHover() {
    const canvas = $("#traffic-canvas");
    if (!canvas) return;
    canvas.addEventListener("mousemove", (e) => {
      const rect = canvas.getBoundingClientRect();
      chartHoverX = e.clientX - rect.left;
      drawTrafficChart();
    });
    canvas.addEventListener("mouseleave", () => {
      chartHoverX = null;
      const tip = $("#chart-tooltip");
      if (tip) tip.classList.remove("visible");
      drawTrafficChart();
    });
  }

  function drawTrafficChart() {
    const canvas = $("#traffic-canvas");
    if (!canvas) return;
    const rect = canvas.getBoundingClientRect();
    if (rect.width < 20 || rect.height < 20) return;

    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    if (canvas.width !== Math.round(rect.width * dpr) || canvas.height !== Math.round(rect.height * dpr)) {
      canvas.width = Math.round(rect.width * dpr);
      canvas.height = Math.round(rect.height * dpr);
    }

    const ctx = canvas.getContext("2d");
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const W = rect.width;
    const H = rect.height;
    ctx.clearRect(0, 0, W, H);

    const series = APP.telemetry?.series || [];
    const padL = 62, padR = 14, padT = 14, padB = 26;
    const plotW = W - padL - padR;
    const plotH = H - padT - padB;

    const style = getComputedStyle(document.documentElement);
    const colBlue = style.getPropertyValue("--accent-blue").trim() || "#006fff";
    const colGreen = style.getPropertyValue("--accent-emerald").trim() || "#0fb872";
    const colGrid = style.getPropertyValue("--chart-grid").trim() || "rgba(15,23,42,0.07)";
    const colText = style.getPropertyValue("--text-tertiary").trim() || "#8492a6";

    let maxVal = 1_000_000; // minimum 1 Mbps scale
    for (const pt of series) {
      if (pt.dn_bps > maxVal) maxVal = pt.dn_bps;
      if (pt.up_bps > maxVal) maxVal = pt.up_bps;
    }
    // Nice rounded ceiling
    const mag = Math.pow(10, Math.floor(Math.log10(maxVal)));
    maxVal = Math.ceil((maxVal * 1.15) / mag) * mag;

    const peakEl = $("#chart-peak");
    if (peakEl && series.length) {
      const pDn = Math.max(...series.map((p) => p.dn_bps));
      const pUp = Math.max(...series.map((p) => p.up_bps));
      peakEl.textContent = `峰值 ↓ ${fmtBps(pDn)}  ·  ↑ ${fmtBps(pUp)}`;
    }

    // Horizontal gridlines & Y labels
    ctx.font = `500 11px ${style.getPropertyValue("--font-mono")}`;
    ctx.fillStyle = colText;
    ctx.textAlign = "right";
    ctx.textBaseline = "middle";
    const rows = 4;
    for (let i = 0; i <= rows; i++) {
      const y = padT + (plotH * i) / rows;
      const val = maxVal * (1 - i / rows);
      ctx.strokeStyle = colGrid;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(padL, Math.round(y) + 0.5);
      ctx.lineTo(W - padR, Math.round(y) + 0.5);
      ctx.stroke();
      ctx.fillText(fmtBps(val), padL - 8, y);
    }

    if (series.length < 2) {
      ctx.textAlign = "center";
      ctx.fillText("等待采集实时流量采样…", padL + plotW / 2, padT + plotH / 2);
      return;
    }

    const xOf = (idx) => padL + (plotW * idx) / (series.length - 1);
    const yOf = (val) => padT + plotH * (1 - Math.min(1, val / maxVal));

    // X time ticks (edge-aligned so leftmost/rightmost timestamps never clip)
    ctx.textBaseline = "top";
    const ticks = Math.min(5, series.length);
    for (let i = 0; i < ticks; i++) {
      const idx = Math.round(((series.length - 1) * i) / (ticks - 1));
      ctx.textAlign = i === 0 ? "left" : i === ticks - 1 ? "right" : "center";
      ctx.fillText(fmtTime(series[idx].ts), xOf(idx), H - padB + 8);
    }

    function drawSpline(key, color, alphaTop) {
      const pts = series.map((p, i) => [xOf(i), yOf(p[key] || 0)]);
      const trace = () => {
        ctx.beginPath();
        ctx.moveTo(pts[0][0], pts[0][1]);
        for (let i = 0; i < pts.length - 1; i++) {
          const p0 = pts[Math.max(0, i - 1)];
          const p1 = pts[i];
          const p2 = pts[i + 1];
          const p3 = pts[Math.min(pts.length - 1, i + 2)];
          const cp1x = p1[0] + (p2[0] - p0[0]) / 6;
          const cp1y = Math.max(padT, Math.min(padT + plotH, p1[1] + (p2[1] - p0[1]) / 6));
          const cp2x = p2[0] - (p3[0] - p1[0]) / 6;
          const cp2y = Math.max(padT, Math.min(padT + plotH, p2[1] - (p3[1] - p1[1]) / 6));
          ctx.bezierCurveTo(cp1x, cp1y, cp2x, cp2y, p2[0], p2[1]);
        }
      };

      // Area fill
      trace();
      ctx.lineTo(pts[pts.length - 1][0], padT + plotH);
      ctx.lineTo(pts[0][0], padT + plotH);
      ctx.closePath();
      const grad = ctx.createLinearGradient(0, padT, 0, padT + plotH);
      grad.addColorStop(0, alphaTop);
      grad.addColorStop(1, "rgba(0,0,0,0)");
      ctx.fillStyle = grad;
      ctx.fill();

      // Crisp stroke
      trace();
      ctx.strokeStyle = color;
      ctx.lineWidth = 2.1;
      ctx.lineJoin = "round";
      ctx.stroke();
    }

    drawSpline("dn_bps", colGreen, "rgba(15, 184, 114, 0.22)");
    drawSpline("up_bps", colBlue, "rgba(0, 111, 255, 0.16)");

    // Crosshair hover inspection
    const tip = $("#chart-tooltip");
    if (chartHoverX !== null && chartHoverX >= padL && chartHoverX <= W - padR) {
      const ratio = (chartHoverX - padL) / plotW;
      const idx = Math.max(0, Math.min(series.length - 1, Math.round(ratio * (series.length - 1))));
      const pt = series[idx];
      const cx = xOf(idx);
      const yDn = yOf(pt.dn_bps);
      const yUp = yOf(pt.up_bps);

      ctx.strokeStyle = colText;
      ctx.lineWidth = 1;
      ctx.setLineDash([3, 3]);
      ctx.beginPath();
      ctx.moveTo(cx, padT);
      ctx.lineTo(cx, padT + plotH);
      ctx.stroke();
      ctx.setLineDash([]);

      for (const [y, col] of [[yDn, colGreen], [yUp, colBlue]]) {
        ctx.fillStyle = "#fff";
        ctx.strokeStyle = col;
        ctx.lineWidth = 2.4;
        ctx.beginPath();
        ctx.arc(cx, y, 4, 0, Math.PI * 2);
        ctx.fill();
        ctx.stroke();
      }

      if (tip) {
        tip.innerHTML = `
          <div class="mono muted" style="font-size:11px;margin-bottom:4px;">${fmtTime(pt.ts)}</div>
          <div class="num" style="color:var(--accent-emerald);font-weight:650;">↓ 下行 ${fmtBps(pt.dn_bps)}</div>
          <div class="num" style="color:var(--accent-blue);font-weight:650;">↑ 上行 ${fmtBps(pt.up_bps)}</div>
        `;
        const left = cx + 14 + 160 > W ? cx - 168 : cx + 14;
        tip.style.left = `${Math.max(8, left)}px`;
        tip.style.top = `${Math.max(10, Math.min(yDn, yUp) - 10)}px`;
        tip.classList.add("visible");
      }
    }
  }

  // ========================================================================
  //  VIEW 2: Interactive SVG Network Topology (Ubiquiti UniFi Style)
  // ========================================================================
  function renderTopologyPage() {
    $("#view-root").innerHTML = `
      <div class="topo-layout">
        <div class="topo-stage" id="topo-stage">
          <svg id="topo-svg" class="topo-svg" xmlns="http://www.w3.org/2000/svg"></svg>
          <div class="topo-legend">
            <span class="topo-legend-item"><i class="topo-line" style="background:#7c3aed;"></i>WG-TCP 伪装</span>
            <span class="topo-legend-item"><i class="topo-line" style="background:#0fb872;"></i>WireGuard</span>
            <span class="topo-legend-item"><i class="topo-line" style="background:#e5930b;"></i>IX 内网直转</span>
            <span class="topo-legend-item"><i class="topo-line" style="background:#0891b2;"></i>iptables 直转</span>
          </div>
          <div class="topo-controls">
            <button class="btn btn-ghost btn-sm" id="topo-zoom-in" title="放大">+</button>
            <button class="btn btn-ghost btn-sm" id="topo-zoom-out" title="缩小">−</button>
            <button class="btn btn-ghost btn-sm" id="topo-fit" title="重置视图">适应</button>
          </div>
        </div>

        <aside class="topo-inspector">
          <div class="card-head">
            <h2 class="card-title">对象检查器</h2>
            <span class="card-sub">点击节点或连线</span>
          </div>
          <div class="topo-inspector-body" id="topo-inspector-body"></div>
        </aside>
      </div>
    `;

    const stage = $("#topo-stage");
    let dragging = false, sx = 0, sy = 0, ox = 0, oy = 0;

    stage.addEventListener("wheel", (e) => {
      e.preventDefault();
      const factor = e.deltaY < 0 ? 1.1 : 0.9;
      APP.topoTransform.k = Math.max(0.45, Math.min(2.2, APP.topoTransform.k * factor));
      applyTopoTransform();
    }, { passive: false });

    stage.addEventListener("mousedown", (e) => {
      if (e.target.closest("[data-topo-click]")) return;
      dragging = true;
      sx = e.clientX; sy = e.clientY;
      ox = APP.topoTransform.x; oy = APP.topoTransform.y;
    });
    window.addEventListener("mousemove", (e) => {
      if (!dragging) return;
      APP.topoTransform.x = ox + (e.clientX - sx);
      APP.topoTransform.y = oy + (e.clientY - sy);
      applyTopoTransform();
    });
    window.addEventListener("mouseup", () => { dragging = false; });

    $("#topo-zoom-in").addEventListener("click", () => { APP.topoTransform.k = Math.min(2.2, APP.topoTransform.k * 1.18); applyTopoTransform(); });
    $("#topo-zoom-out").addEventListener("click", () => { APP.topoTransform.k = Math.max(0.45, APP.topoTransform.k / 1.18); applyTopoTransform(); });
    $("#topo-fit").addEventListener("click", () => { APP.topoTransform = { x: 0, y: 0, k: 1 }; applyTopoTransform(); });

    renderTopology();
  }

  function applyTopoTransform() {
    const vp = $("#topo-viewport");
    if (vp) vp.setAttribute("transform", `translate(${APP.topoTransform.x}, ${APP.topoTransform.y}) scale(${APP.topoTransform.k})`);
  }

  function renderTopology() {
    const svg = $("#topo-svg");
    if (!svg || !APP.state) return;
    const st = APP.state;
    const latest = APP.telemetry?.latest || {};

    // Assign column depth for each node based on chain positions
    const roles = {};
    for (const n of st.nodes) roles[n.name] = { entry: false, mid: false, exit: false };
    for (const c of st.chains) {
      if (c.error || !c.nodes.length) continue;
      roles[c.nodes[0]].entry = true;
      roles[c.nodes[c.nodes.length - 1]].exit = true;
      for (let i = 1; i < c.nodes.length - 1; i++) roles[c.nodes[i]].mid = true;
    }

    const cols = [[], [], []]; // col 0: entry, col 1: mid/relay, col 2: exit
    for (const n of st.nodes) {
      const r = roles[n.name];
      if (r.entry && !r.exit) cols[0].push(n);
      else if (r.mid && !r.entry && !r.exit) cols[1].push(n);
      else if (r.exit) cols[2].push(n);
      else if (n.is_exit) cols[2].push(n);
      else if (n.pub) cols[0].push(n);
      else cols[1].push(n);
    }

    const pos = {};
    const colOf = { __client__: -1, __internet__: 3 };
    const colXs = [214, 484, 758];
    const centerY = 260;
    pos.__client__ = { x: 54, y: centerY };
    pos.__internet__ = { x: 944, y: centerY };

    cols.forEach((arr, ci) => {
      const gap = arr.length === 2 ? 196 : 148;
      const startY = centerY - ((arr.length - 1) * gap) / 2;
      arr.forEach((n, i) => {
        pos[n.name] = { x: colXs[ci], y: startY + i * gap };
        colOf[n.name] = ci;
      });
    });

    // Deduplicate physical edges between nodes
    const edgeMap = new Map();
    for (const c of st.chains) {
      if (c.error) continue;
      const ct = latest.chains?.[c.name] || {};
      // Client -> Entry edge
      const eKey = `__client__->${c.nodes[0]}`;
      if (!edgeMap.has(eKey)) edgeMap.set(eKey, { from: "__client__", to: c.nodes[0], type: "client", chains: [], rtt: -1 });
      edgeMap.get(eKey).chains.push(c);

      // Exit -> Internet edge
      const last = c.nodes[c.nodes.length - 1];
      const iKey = `${last}->__internet__`;
      if (!edgeMap.has(iKey)) edgeMap.set(iKey, { from: last, to: "__internet__", type: "internet", chains: [], rtt: -1 });
      edgeMap.get(iKey).chains.push(c);

      for (let j = 0; j < c.hops.length; j++) {
        const a = c.nodes[j], b = c.nodes[j + 1], ht = c.hops[j];
        const key = `${a}->${b}::${ht}`;
        const hStat = ct.hops?.[j];
        if (!edgeMap.has(key)) {
          edgeMap.set(key, { from: a, to: b, type: ht, chains: [], rtt: hStat?.rtt_ms ?? -1, state: hStat?.state || "good" });
        }
        edgeMap.get(key).chains.push(c);
        if (hStat && hStat.rtt_ms >= 0) edgeMap.get(key).rtt = hStat.rtt_ms;
      }
    }

    const style = getComputedStyle(document.documentElement);
    const cardBg = style.getPropertyValue("--bg-card").trim();
    const borderCol = style.getPropertyValue("--border-strong").trim();
    const txtPri = style.getPropertyValue("--text-primary").trim();
    const txtTer = style.getPropertyValue("--text-tertiary").trim();

    // Build SVG markup (paths layer + floating edge-label layer so badges never hide behind nodes)
    let edgesSvg = "";
    let pillsSvg = "";
    const pairCount = {};
    for (const e of edgeMap.values()) {
      const pk = `${e.from}|${e.to}`;
      pairCount[pk] = (pairCount[pk] || 0) + 1;
    }
    const pairIdx = {};

    for (const [ekey, e] of edgeMap.entries()) {
      const p1 = pos[e.from], p2 = pos[e.to];
      if (!p1 || !p2) continue;
      const pk = `${e.from}|${e.to}`;
      const idx = pairIdx[pk] || 0;
      pairIdx[pk] = idx + 1;
      const total = pairCount[pk];
      let curveOffset = total > 1 ? (idx - (total - 1) / 2) * 58 : 0;

      // Gracefully arc skip-column edges above/below the middle column so they never cross behind middle nodes
      const colSpan = Math.abs((colOf[e.to] ?? 0) - (colOf[e.from] ?? 0));
      const hasMid = cols[1].length > 0;
      if (colSpan >= 2 && hasMid && e.type !== "client" && e.type !== "internet") {
        const goTop = p2.y <= centerY;
        curveOffset += goTop ? -145 : 145;
      }

      const x1 = p1.x + (e.from === "__client__" ? 30 : 76);
      const x2 = p2.x - (e.to === "__internet__" ? 30 : 76);
      const cx = (x1 + x2) / 2;
      const cy = (p1.y + p2.y) / 2 + curveOffset;
      const pathD = `M ${x1} ${p1.y} Q ${cx} ${cy} ${x2} ${p2.y}`;

      // True point on quadratic Bezier at t = 0.5
      const bx = 0.25 * x1 + 0.5 * cx + 0.25 * x2;
      const by = 0.25 * p1.y + 0.5 * cy + 0.25 * p2.y;

      const col = e.type === "client" || e.type === "internet" ? "#94a3b8" : (HOP_COLORS[e.type] || "#006fff");
      const isSelected = APP.topoSelected?.kind === "edge" && APP.topoSelected.id === ekey;
      const sw = isSelected ? 3.8 : (e.type === "wg-tcp" ? 2.8 : 2.2);
      const isDash = e.type === "direct-lan" || e.type === "direct";

      edgesSvg += `
        <g data-topo-click="edge" data-topo-id="${esc(ekey)}" style="cursor:pointer;">
          <path d="${pathD}" fill="none" stroke="transparent" stroke-width="18"/>
          <path d="${pathD}" fill="none" stroke="${col}" stroke-width="${sw}" stroke-opacity="${e.type === "client" || e.type === "internet" ? 0.35 : 0.24}"/>
          <path d="${pathD}" fill="none" stroke="${col}" stroke-width="${sw}" class="${e.type === "client" || e.type === "internet" ? "" : "topo-edge-flow"}" ${isDash ? 'stroke-dasharray="5 6"' : ""}/>
        </g>
      `;
      if (e.type !== "client" && e.type !== "internet") {
        const lbl = `${e.type === "wg-tcp" ? "WG·TCP" : e.type === "wg" ? "WG" : e.type === "direct-lan" ? "IX" : "直转"}${e.rtt >= 0 ? ` · ${e.rtt}ms` : ""}`;
        const bw = Math.max(58, lbl.length * 7.2 + 16);
        pillsSvg += `
          <g data-topo-click="edge" data-topo-id="${esc(ekey)}" style="cursor:pointer;">
            <rect x="${bx - bw / 2}" y="${by - 11}" width="${bw}" height="22" rx="11" fill="${cardBg}" stroke="${col}" stroke-width="${isSelected ? 2 : 1.2}"/>
            <text x="${bx}" y="${by + 4}" text-anchor="middle" font-size="10.5" font-weight="700" fill="${col}" font-family="ui-monospace,monospace">${esc(lbl)}</text>
          </g>
        `;
      }
    }

    // Endpoints: Client & Internet
    let nodesSvg = `
      <g transform="translate(${pos.__client__.x}, ${pos.__client__.y})">
        <circle r="30" fill="${cardBg}" stroke="${borderCol}" stroke-width="1.5"/>
        <text y="-2" text-anchor="middle" font-size="11.5" font-weight="700" fill="${txtPri}">Surge</text>
        <text y="13" text-anchor="middle" font-size="9.5" fill="${txtTer}">客户端</text>
      </g>
      <g transform="translate(${pos.__internet__.x}, ${pos.__internet__.y})">
        <circle r="30" fill="${cardBg}" stroke="${borderCol}" stroke-width="1.5"/>
        <text y="-2" text-anchor="middle" font-size="11.5" font-weight="700" fill="${txtPri}">Internet</text>
        <text y="13" text-anchor="middle" font-size="9.5" fill="${txtTer}">目标网络</text>
      </g>
    `;

    // VPS Node Cards in SVG
    for (const n of st.nodes) {
      const p = pos[n.name];
      if (!p) continue;
      const nt = latest.nodes?.[n.name] || { status: "offline" };
      const dotCol = nt.status === "online" ? "#0fb872" : nt.status === "manual" ? "#e5930b" : "#e5484d";
      const isSelected = APP.topoSelected?.kind === "node" && APP.topoSelected.id === n.name;
      const strokeCol = isSelected ? "#006fff" : borderCol;
      const tags = [];
      if (n.exit_snell) tags.push(`Snell${n.snell_ver}`);
      if (n.exit_ss) tags.push("SS2022");
      if (n.exit_wg) tags.push("WG");
      if (n.exit_wgtcp) tags.push("WG-TCP");
      const subTxt = n.pub || (n.lan ? `IX ${n.lan}` : "无公网入口");
      const metaTxt = tags.length ? tags.join(" · ") : `${MODE_LABELS[n.mode]} · ${n.bb_ip}`;

      nodesSvg += `
        <g transform="translate(${p.x - 76}, ${p.y - 42})" data-topo-click="node" data-topo-id="${esc(n.name)}" style="cursor:pointer;">
          <rect width="152" height="84" rx="14" fill="${cardBg}" stroke="${strokeCol}" stroke-width="${isSelected ? 2.2 : 1.2}"/>
          <circle cx="17" cy="22" r="4.5" fill="${dotCol}"/>
          <text x="28" y="26" font-size="13.5" font-weight="700" fill="${txtPri}">${esc(n.name)}</text>
          <text x="139" y="25" text-anchor="end" font-size="10.5" fill="${txtTer}" font-family="ui-monospace,monospace">#${n.id}</text>
          <text x="14" y="47" font-size="11" fill="${txtTer}" font-family="ui-monospace,monospace">${esc(subTxt.slice(0, 19))}</text>
          <text x="14" y="68" font-size="10.5" font-weight="600" fill="${tags.length ? "#006fff" : txtTer}">${esc(metaTxt.slice(0, 22))}</text>
        </g>
      `;
    }

    svg.setAttribute("viewBox", "0 0 1000 520");
    svg.innerHTML = `<g id="topo-viewport">${edgesSvg}${nodesSvg}${pillsSvg}</g>`;
    applyTopoTransform();

    $$("[data-topo-click]", svg).forEach((el) => {
      el.addEventListener("click", (ev) => {
        ev.stopPropagation();
        APP.topoSelected = { kind: el.dataset.topoClick, id: el.dataset.topoId };
        renderTopology();
      });
    });

    renderTopoInspector(edgeMap);
  }

  function renderTopoInspector(edgeMap) {
    const box = $("#topo-inspector-body");
    if (!box) return;
    const st = APP.state;
    const latest = APP.telemetry?.latest || {};

    if (!APP.topoSelected) {
      if (st.nodes.length) APP.topoSelected = { kind: "node", id: st.nodes[0].name };
      else { box.innerHTML = `<div class="empty-state"><p>暂无节点</p></div>`; return; }
    }

    if (APP.topoSelected.kind === "node") {
      const n = st.nodes.find((x) => x.name === APP.topoSelected.id);
      if (!n) { box.innerHTML = `<p class="muted">节点已不存在</p>`; return; }
      const nt = latest.nodes?.[n.name] || { status: "offline" };
      const bbr = nt.bbr || {};
      const fw = st.firewall?.[n.name] || [];
      box.innerHTML = `
        <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:10px;">
          <div>
            <div style="font-size:17px;font-weight:700;">${esc(n.name)} <span class="muted mono" style="font-size:12px;">#${n.id}</span></div>
            <div class="muted" style="font-size:12px;">${MODE_LABELS[n.mode]}管理 · 骨干 ${esc(n.bb_ip)}</div>
          </div>
          <span class="pill ${nt.status === "online" ? "green" : "red"}">${nt.status === "online" ? "在线" : "离线"}</span>
        </div>

        <div class="kv-list">
          <div class="kv-row"><span class="k">公网地址</span><span class="v mono">${esc(n.pub || "无公网入口")}</span></div>
          <div class="kv-row"><span class="k">内网 / IX</span><span class="v mono">${esc(n.lan || "-")}</span></div>
          <div class="kv-row"><span class="k">骨干隧道</span><span class="v mono">${n.wg ? `WG :${n.wg_port}${n.wg_tcp ? ` · TCP :${n.wg_tcp_port}` : ""}` : "未开启"}</span></div>
          <div class="kv-row"><span class="k">系统负载 / 内存</span><span class="v num">${nt.status === "online" ? `${Number(nt.load || 0).toFixed(2)} · ${nt.mem}%` : "-"}</span></div>
          <div class="kv-row"><span class="k">运行时间</span><span class="v num">${fmtUptime(nt.uptime)}</span></div>
          <div class="kv-row"><span class="k">BBR 调优</span><span class="v mono">${esc(bbr.cca || "-")} / ${esc(bbr.qdisc || "-")} (${esc(bbr.profile || "none")})</span></div>
          <div class="kv-row"><span class="k">安全组端口</span><span class="v num">${fw.length} 条规则</span></div>
        </div>

        <div style="display:flex;flex-wrap:wrap;gap:8px;margin-top:18px;">
          <button class="btn btn-primary btn-sm" id="insp-edit">编辑节点</button>
          <button class="btn btn-sm" id="insp-sync">同步部署</button>
          <button class="btn btn-sm" id="insp-diag">节点自检</button>
        </div>
      `;
      $("#insp-edit").addEventListener("click", () => openNodeDrawer(n));
      $("#insp-sync").addEventListener("click", () => { navigate("deploy"); runJob("deploy", { node: n.name }); });
      $("#insp-diag").addEventListener("click", () => { navigate("diagnostics"); runJob("node_check", { node: n.name }); });
      return;
    }

    const edge = edgeMap.get(APP.topoSelected.id);
    if (!edge) { box.innerHTML = `<p class="muted">请选择节点或链路连线</p>`; return; }
    const tun = (latest.tunnels || []).find((t) => (t.a === edge.from && t.b === edge.to) || (t.a === edge.to && t.b === edge.from));
    box.innerHTML = `
      <div style="margin-bottom:12px;">
        <div style="font-size:16px;font-weight:700;" class="mono">${esc(edge.from)} → ${esc(edge.to)}</div>
        <div style="margin-top:6px;"><span class="pill ${edge.type === "wg-tcp" ? "violet" : edge.type === "wg" ? "green" : "amber"}">${esc(HOP_LABELS[edge.type] || edge.type)}</span></div>
      </div>
      <div class="kv-list">
        <div class="kv-row"><span class="k">实测延迟</span><span class="v">${rttPill(edge.rtt)}</span></div>
        ${tun ? `
          <div class="kv-row"><span class="k">隧道握手</span><span class="v num">${fmtAgo(tun.handshake_ago)}</span></div>
          <div class="kv-row"><span class="k">隧道实时下行</span><span class="v num">${fmtBps(tun.dn_bps)}</span></div>
          <div class="kv-row"><span class="k">隧道累计流量</span><span class="v num">↑ ${fmtBytes(tun.tx_bytes)} / ↓ ${fmtBytes(tun.rx_bytes)}</span></div>
        ` : ""}
        <div class="kv-row"><span class="k">承载链路</span><span class="v">${edge.chains.map((c) => esc(c.label)).join("、")}</span></div>
      </div>
    `;
  }

  // ========================================================================
  //  VIEW 3: Nodes Management
  // ========================================================================
  function renderNodes() {
    const st = APP.state;
    const latest = APP.telemetry?.latest || {};

    $("#view-root").innerHTML = `
      <div class="card">
        <div class="card-head">
          <div>
            <h2 class="card-title">全部节点 <span class="card-sub">共 ${st.nodes.length} 台服务器</span></h2>
          </div>
          <button class="btn btn-primary" id="btn-add-node">+ 添加节点</button>
        </div>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr>
                <th>ID / 名称</th>
                <th>管理方式</th>
                <th>公网 / IX 入口</th>
                <th>骨干隧道</th>
                <th>落地协议</th>
                <th>状态 / 同步</th>
                <th style="text-align:right;">操作</th>
              </tr>
            </thead>
            <tbody>
              ${st.nodes.length ? st.nodes.map((n) => {
                const nt = latest.nodes?.[n.name] || {};
                const online = nt.status === "online";
                const exits = [];
                if (n.exit_snell) exits.push(`<span class="pill blue">Snell v${esc(n.snell_ver)} :${esc(n.snell_port)}</span>`);
                if (n.exit_ss) exits.push(`<span class="pill cyan">SS2022 :${esc(n.ss_port)}</span>`);
                if (n.exit_wg) exits.push(`<span class="pill green">WG :${esc(n.exit_wg_port)}</span>`);
                if (n.exit_wgtcp) exits.push(`<span class="pill violet">WG-TCP :${esc(n.exit_wgtcp_port)}</span>`);
                const syncBadge = n.sync_state === "synced"
                  ? `<span class="pill green">已同步</span>`
                  : n.sync_state === "pending"
                    ? `<span class="pill amber">待同步</span>`
                    : `<span class="pill red">未部署</span>`;
                return `
                  <tr>
                    <td>
                      <div style="display:flex;align-items:center;gap:8px;">
                        <span class="dot ${online ? "green pulse" : (n.mode === "manual" ? "amber" : "red")}"></span>
                        <div>
                          <strong>${esc(n.name)}</strong> <span class="mono muted">#${n.id}</span>
                          <div class="mono muted" style="font-size:11px;">${esc(n.bb_ip)}</div>
                        </div>
                      </div>
                    </td>
                    <td>
                      <span class="pill neutral">${MODE_LABELS[n.mode] || n.mode}</span>
                      ${n.relay_via ? `<div class="muted" style="font-size:11px;margin-top:2px;">中继→${esc(n.relay_via)}</div>` : ""}
                      ${n.ssh_jump ? `<div class="muted" style="font-size:11px;margin-top:2px;">跳板↗${esc(n.ssh_jump)}</div>` : ""}
                    </td>
                    <td class="mono" style="font-size:12px;">
                      <div>${n.pub ? esc(n.pub) : `<span class="muted">无公网入口</span>`}</div>
                      ${n.lan ? `<div style="color:var(--accent-amber);">IX: ${esc(n.lan)}</div>` : ""}
                    </td>
                    <td class="mono" style="font-size:12px;">
                      ${n.wg ? `<span class="pill green">WG :${esc(n.wg_port)}</span> ${n.wg_tcp ? `<span class="pill violet">TCP :${esc(n.wg_tcp_port)}</span>` : ""}` : `<span class="muted">直转模式</span>`}
                    </td>
                    <td><div style="display:flex;flex-wrap:wrap;gap:4px;">${exits.join("") || `<span class="muted">-</span>`}</div></td>
                    <td>${syncBadge}</td>
                    <td style="text-align:right;white-space:nowrap;">
                      ${(n.mode === "agent" || n.mode === "manual") ? `<button class="btn btn-sm" data-node-cmd="${esc(n.name)}">接入命令</button> ` : ""}
                      <button class="btn btn-sm" data-node-edit="${esc(n.name)}">编辑</button>
                      <button class="btn btn-danger btn-sm" data-node-del="${esc(n.name)}">删除</button>
                    </td>
                  </tr>
                `;
              }).join("") : `<tr><td colspan="7"><div class="empty-state"><h4>尚未添加任何节点</h4><p>添加您的入口机、中转机和落地机以开始组网</p></div></td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    `;

    $("#btn-add-node").addEventListener("click", () => openNodeDrawer(null));
    $$("[data-node-edit]").forEach((b) => b.addEventListener("click", () => {
      const n = st.nodes.find((x) => x.name === b.dataset.nodeEdit);
      if (n) openNodeDrawer(n);
    }));
    $$("[data-node-cmd]").forEach((b) => b.addEventListener("click", () => showNodeCommand(b.dataset.nodeCmd)));
    $$("[data-node-del]").forEach((b) => b.addEventListener("click", async () => {
      const name = b.dataset.nodeDel;
      if (!confirm(`确认删除节点「${name}」？控制端记录将被移除。`)) return;
      try {
        await api("DELETE", `/api/nodes/${encodeURIComponent(name)}`);
        toast(`已删除节点 ${name}`);
        await refreshAll(true);
      } catch (e) { toast(e.message, "err"); }
    }));
  }

  async function showNodeCommand(name) {
    try {
      const res = await api("GET", `/api/nodes/${encodeURIComponent(name)}/command`);
      openDrawer(
        `节点 ${name} 部署 / 接入命令`,
        `
          <p class="text-sec" style="margin-top:0;">${esc(res.note)}</p>
          <div class="code-box" style="white-space:pre-wrap;word-break:break-all;">${esc(res.command || "无需手动命令")}</div>
        `,
        `
          <button class="btn" id="cmd-close">关闭</button>
          ${res.command ? `<button class="btn btn-primary" id="cmd-copy">复制命令</button>` : ""}
        `
      );
      $("#cmd-close").addEventListener("click", closeDrawer);
      if (res.command) $("#cmd-copy").addEventListener("click", () => copyText(res.command, "已复制接入命令"));
    } catch (e) { toast(e.message, "err"); }
  }

  function openNodeDrawer(node) {
    const isEdit = !!node;
    const d = node || {
      name: "", mode: "agent", ssh_host: "", ssh_port: "22", ssh_user: "root", ssh_jump: "",
      pub: "", lan: "", wg: true, wg_port: "51820", wg_tcp: true, wg_tcp_port: "51822", mtu: "1380",
      exit_wg: false, exit_wg_port: "51821", exit_wgtcp: false, exit_wgtcp_port: "51823",
      exit_ss: false, ss_port: "39210", ss_method: "2022-blake3-aes-128-gcm",
      exit_snell: false, snell_port: "44380", snell_ver: "5", snell_obfs: "off", snell_obfs_host: "bing.com", snell_mode: "default",
      relay_via: "", relay_host: "", relay_port: "",
    };
    const otherNodes = (APP.state?.nodes || []).filter((x) => x.name !== d.name);

    openDrawer(
      isEdit ? `编辑节点 · ${d.name}` : "添加新节点",
      `
        <form id="node-form">
          <div class="section-label">基础身份与管理方式</div>
          <div class="form-row-2">
            <div class="field">
              <label>节点名称</label>
              <input name="name" type="text" value="${esc(d.name)}" placeholder="如 cn / ix / hk / jp" ${isEdit ? "disabled" : "required"} />
            </div>
            <div class="field">
              <label>管理方式</label>
              <select name="mode" id="nf-mode">
                <option value="local"${d.mode === "local" ? " selected" : ""}>本机 (local)</option>
                <option value="agent"${d.mode === "agent" ? " selected" : ""}>被控端免 SSH (agent)</option>
                <option value="ssh"${d.mode === "ssh" ? " selected" : ""}>远程 SSH (ssh)</option>
                <option value="manual"${d.mode === "manual" ? " selected" : ""}>纯手动导入 (manual)</option>
              </select>
            </div>
          </div>

          <div id="nf-ssh-box" class="${d.mode === "ssh" ? "" : "hidden"}">
            <div class="form-row-3">
              <div class="field"><label>SSH 地址</label><input name="ssh_host" type="text" value="${esc(d.ssh_host)}" placeholder="IP 或域名" /></div>
              <div class="field"><label>SSH 端口</label><input name="ssh_port" type="number" value="${esc(d.ssh_port || 22)}" /></div>
              <div class="field"><label>SSH 用户</label><input name="ssh_user" type="text" value="${esc(d.ssh_user || "root")}" /></div>
            </div>
            <div class="field">
              <label>SSH 跳板机（可选）</label>
              <select name="ssh_jump">
                <option value="">直连（不使用跳板机）</option>
                ${otherNodes.filter((x) => x.mode === "ssh").map((x) => `<option value="${esc(x.name)}"${d.ssh_jump === x.name ? " selected" : ""}>${esc(x.name)}</option>`).join("")}
              </select>
            </div>
          </div>

          <div id="nf-agent-box" class="${d.mode === "agent" ? "" : "hidden"}">
            <div class="form-row-2">
              <div class="field">
                <label>被控端接入中继（无外网 IX 机用）</label>
                <select name="relay_via">
                  <option value="">直连控制端</option>
                  ${otherNodes.map((x) => `<option value="${esc(x.name)}"${d.relay_via === x.name ? " selected" : ""}>经由 ${esc(x.name)}</option>`).join("")}
                </select>
              </div>
              <div class="field"><label>中继访问地址（可选）</label><input name="relay_host" type="text" value="${esc(d.relay_host)}" placeholder="留空自动使用内网/公网 IP" /></div>
            </div>
          </div>

          <div class="section-label">网络入口地址</div>
          <div class="form-row-2">
            <div class="field"><label>公网 IP / 域名 <span class="field-hint">无公网留空</span></label><input name="pub" type="text" value="${esc(d.pub)}" placeholder="例 1.2.3.4" /></div>
            <div class="field"><label>内网 / IX 地址 <span class="field-hint">可选</span></label><input name="lan" type="text" value="${esc(d.lan)}" placeholder="例 10.18.0.25" /></div>
          </div>

          <div class="section-label">WireGuard 骨干隧道与 WG-TCP 伪装</div>
          <div class="switch-row">
            <div class="info"><strong>部署 WireGuard 骨干隧道</strong><span>节点间端到端加密隧道，可穿透 NAT</span></div>
            <label class="switch"><input type="checkbox" name="wg" id="nf-wg"${d.wg ? " checked" : ""}><span class="switch-track"></span></label>
          </div>
          <div id="nf-wg-box" class="${d.wg ? "" : "hidden"}">
            <div class="form-row-2">
              <div class="field"><label>WG 骨干 UDP 端口</label><input name="wg_port" type="number" value="${esc(d.wg_port || 51820)}" /></div>
              <div class="field"><label>骨干 MTU</label><input name="mtu" type="number" value="${esc(d.mtu || 1380)}" /></div>
            </div>
            <div class="switch-row">
              <div class="info"><strong>启用 WG-TCP 伪装 (FakeTCP / Phantun)</strong><span>将 WireGuard UDP 伪装为 TCP，躲避运营商 UDP QoS 限速</span></div>
              <label class="switch"><input type="checkbox" name="wg_tcp" id="nf-wgtcp"${d.wg_tcp ? " checked" : ""}><span class="switch-track"></span></label>
            </div>
            <div id="nf-wgtcp-box" class="field ${d.wg_tcp ? "" : "hidden"}">
              <label>WG-TCP 伪装监听 TCP 端口</label>
              <input name="wg_tcp_port" type="number" value="${esc(d.wg_tcp_port || 51822)}" />
            </div>
          </div>

          <div class="section-label">落地代理服务（出口节点按需开启）</div>
          <div class="switch-row">
            <div class="info"><strong>Snell 落地服务 (v4 / v5 / v6)</strong><span>Surge 原生高速低延迟协议，自动生成 32 位 PSK</span></div>
            <label class="switch"><input type="checkbox" name="exit_snell" id="nf-snell"${d.exit_snell ? " checked" : ""}><span class="switch-track"></span></label>
          </div>
          <div id="nf-snell-box" class="${d.exit_snell ? "" : "hidden"}" style="padding-left:8px;">
            <div class="form-row-3">
              <div class="field"><label>Snell 端口</label><input name="snell_port" type="number" value="${esc(d.snell_port || 44380)}" /></div>
              <div class="field">
                <label>Snell 版本</label>
                <select name="snell_ver" id="nf-snell-ver">
                  <option value="5"${d.snell_ver === "5" ? " selected" : ""}>v5 (推荐)</option>
                  <option value="6"${d.snell_ver === "6" ? " selected" : ""}>v6 (最新)</option>
                  <option value="4"${d.snell_ver === "4" ? " selected" : ""}>v4 (经典)</option>
                </select>
              </div>
              <div class="field" id="nf-snell-mode-box">
                <label>v6 传输模式</label>
                <select name="snell_mode">
                  <option value="default"${d.snell_mode === "default" ? " selected" : ""}>default</option>
                  <option value="unshaped"${d.snell_mode === "unshaped" ? " selected" : ""}>unshaped</option>
                  <option value="unsafe-raw"${d.snell_mode === "unsafe-raw" ? " selected" : ""}>unsafe-raw</option>
                </select>
              </div>
            </div>
          </div>

          <div class="switch-row">
            <div class="info"><strong>Shadowsocks 2022 落地服务</strong><span>全平台通用，基于 shadowsocks-rust AEAD 2022</span></div>
            <label class="switch"><input type="checkbox" name="exit_ss" id="nf-ss"${d.exit_ss ? " checked" : ""}><span class="switch-track"></span></label>
          </div>
          <div id="nf-ss-box" class="${d.exit_ss ? "" : "hidden"}" style="padding-left:8px;">
            <div class="form-row-2">
              <div class="field"><label>SS2022 端口</label><input name="ss_port" type="number" value="${esc(d.ss_port || 39210)}" /></div>
              <div class="field">
                <label>加密方式</label>
                <select name="ss_method">
                  <option value="2022-blake3-aes-128-gcm"${d.ss_method === "2022-blake3-aes-128-gcm" ? " selected" : ""}>2022-blake3-aes-128-gcm</option>
                  <option value="2022-blake3-aes-256-gcm"${d.ss_method === "2022-blake3-aes-256-gcm" ? " selected" : ""}>2022-blake3-aes-256-gcm</option>
                  <option value="2022-blake3-chacha20-poly1305"${d.ss_method === "2022-blake3-chacha20-poly1305" ? " selected" : ""}>2022-blake3-chacha20-poly1305</option>
                </select>
              </div>
            </div>
          </div>

          <div class="switch-row">
            <div class="info"><strong>WireGuard 原生 UDP 落地</strong><span>标准 WireGuard / Surge WireGuard 多设备直连</span></div>
            <label class="switch"><input type="checkbox" name="exit_wg" id="nf-exwg"${d.exit_wg ? " checked" : ""}><span class="switch-track"></span></label>
          </div>
          <div id="nf-exwg-box" class="field ${d.exit_wg ? "" : "hidden"}" style="padding-left:8px;">
            <label>WireGuard 落地 UDP 端口</label>
            <input name="exit_wg_port" type="number" value="${esc(d.exit_wg_port || 51821)}" />
          </div>

          <div class="switch-row">
            <div class="info"><strong>WG-TCP (FakeTCP) 落地服务</strong><span>面向 Linux / OpenWrt / 旁路由配合 phantun_client 接入</span></div>
            <label class="switch"><input type="checkbox" name="exit_wgtcp" id="nf-exwgtcp"${d.exit_wgtcp ? " checked" : ""}><span class="switch-track"></span></label>
          </div>
          <div id="nf-exwgtcp-box" class="field ${d.exit_wgtcp ? "" : "hidden"}" style="padding-left:8px;">
            <label>WG-TCP 落地 TCP 端口</label>
            <input name="exit_wgtcp_port" type="number" value="${esc(d.exit_wgtcp_port || 51823)}" />
          </div>
        </form>
      `,
      `
        <button class="btn" id="nf-cancel">取消</button>
        <button class="btn btn-primary" id="nf-save">${isEdit ? "保存修改" : "创建节点"}</button>
      `
    );

    const syncVis = () => {
      const m = $("#nf-mode").value;
      $("#nf-ssh-box").classList.toggle("hidden", m !== "ssh");
      $("#nf-agent-box").classList.toggle("hidden", m !== "agent");
      $("#nf-wg-box").classList.toggle("hidden", !$("#nf-wg").checked);
      $("#nf-wgtcp-box").classList.toggle("hidden", !$("#nf-wgtcp").checked);
      $("#nf-snell-box").classList.toggle("hidden", !$("#nf-snell").checked);
      $("#nf-snell-mode-box").classList.toggle("hidden", $("#nf-snell-ver").value !== "6");
      $("#nf-ss-box").classList.toggle("hidden", !$("#nf-ss").checked);
      $("#nf-exwg-box").classList.toggle("hidden", !$("#nf-exwg").checked);
      $("#nf-exwgtcp-box").classList.toggle("hidden", !$("#nf-exwgtcp").checked);
    };
    ["#nf-mode", "#nf-wg", "#nf-wgtcp", "#nf-snell", "#nf-snell-ver", "#nf-ss", "#nf-exwg", "#nf-exwgtcp"].forEach((s) => $(s).addEventListener("change", syncVis));
    syncVis();

    $("#nf-cancel").addEventListener("click", closeDrawer);
    $("#nf-save").addEventListener("click", async () => {
      const fd = new FormData($("#node-form"));
      const payload = {
        name: isEdit ? d.name : fd.get("name"),
        mode: fd.get("mode"),
        ssh_host: fd.get("ssh_host"),
        ssh_port: fd.get("ssh_port"),
        ssh_user: fd.get("ssh_user"),
        ssh_jump: fd.get("ssh_jump"),
        relay_via: fd.get("relay_via"),
        relay_host: fd.get("relay_host"),
        pub: fd.get("pub"),
        lan: fd.get("lan"),
        wg: $("#nf-wg").checked,
        wg_port: fd.get("wg_port"),
        mtu: fd.get("mtu"),
        wg_tcp: $("#nf-wgtcp").checked,
        wg_tcp_port: fd.get("wg_tcp_port"),
        exit_snell: $("#nf-snell").checked,
        snell_port: fd.get("snell_port"),
        snell_ver: fd.get("snell_ver"),
        snell_mode: fd.get("snell_mode"),
        exit_ss: $("#nf-ss").checked,
        ss_port: fd.get("ss_port"),
        ss_method: fd.get("ss_method"),
        exit_wg: $("#nf-exwg").checked,
        exit_wg_port: fd.get("exit_wg_port"),
        exit_wgtcp: $("#nf-exwgtcp").checked,
        exit_wgtcp_port: fd.get("exit_wgtcp_port"),
      };
      try {
        if (isEdit) await api("PUT", `/api/nodes/${encodeURIComponent(d.name)}`, payload);
        else await api("POST", "/api/nodes", payload);
        closeDrawer();
        toast(isEdit ? `节点 ${d.name} 已更新` : `已添加节点 ${payload.name}`);
        await refreshAll(true);
      } catch (e) { toast(e.message, "err"); }
    });
  }

  // ========================================================================
  //  VIEW 4: Chains & Multi-Hop Builder
  // ========================================================================
  function renderChains() {
    const st = APP.state;
    const latest = APP.telemetry?.latest || {};

    $("#view-root").innerHTML = `
      <div class="card">
        <div class="card-head">
          <div><h2 class="card-title">转发链路编排 <span class="card-sub">共 ${st.chains.length} 条链路</span></h2></div>
          <button class="btn btn-primary" id="btn-add-chain">+ 新建链路</button>
        </div>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr>
                <th>名称 / 入口</th>
                <th>协议</th>
                <th>转发通路</th>
                <th>实时速率</th>
                <th>设备 / 客户端</th>
                <th style="text-align:right;">操作</th>
              </tr>
            </thead>
            <tbody>
              ${st.chains.length ? st.chains.map((c) => {
                const ct = latest.chains?.[c.name] || {};
                const svcColor = { snell: "blue", ss: "cyan", wg: "green", wgtcp: "violet" }[c.svc] || "neutral";
                let ribbon = `<div class="path-ribbon">`;
                c.nodes.forEach((nn, i) => {
                  ribbon += `<span class="path-node">${esc(nn)}</span>`;
                  if (i < c.hops.length) {
                    const ht = c.hops[i];
                    ribbon += `<span class="path-hop ${esc(ht)}">${esc(HOP_LABELS[ht] || ht)} →</span>`;
                  }
                });
                ribbon += `</div>`;
                if (c.error) ribbon += `<div style="color:var(--accent-red);font-size:11.5px;margin-top:4px;">⚠ ${esc(c.error)}</div>`;

                return `
                  <tr>
                    <td>
                      <strong>${esc(c.label)}</strong> <span class="muted mono" style="font-size:11.5px;">(${esc(c.name)})</span>
                      <div class="mono muted" style="font-size:11.5px;">${esc(c.effective_host)}:${esc(c.effective_port)} · ${esc(c.proto)}</div>
                    </td>
                    <td><span class="pill ${svcColor}">${esc(c.svc_label)}</span></td>
                    <td>${ribbon}</td>
                    <td class="num">
                      <div style="color:var(--accent-emerald);font-weight:600;">↓ ${fmtBps(ct.dn_bps)}</div>
                      <div style="color:var(--accent-blue);font-size:11.5px;">↑ ${fmtBps(ct.up_bps)}</div>
                    </td>
                    <td>
                      ${(c.svc === "wg" || c.svc === "wgtcp")
                        ? `<button class="btn btn-sm" data-chain-clients="${esc(c.name)}">${c.clients.length} 台设备 · 管理</button>`
                        : `<span class="muted">共享凭据</span>`}
                    </td>
                    <td style="text-align:right;white-space:nowrap;">
                      <button class="btn btn-sm" data-chain-edit="${esc(c.name)}">编辑</button>
                      <button class="btn btn-danger btn-sm" data-chain-del="${esc(c.name)}">删除</button>
                    </td>
                  </tr>
                `;
              }).join("") : `<tr><td colspan="6"><div class="empty-state"><h4>暂无链路</h4><p>点击右上角「新建链路」可视化编排多跳中转路径</p></div></td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    `;

    $("#btn-add-chain").addEventListener("click", () => openChainDrawer(null));
    $$("[data-chain-edit]").forEach((b) => b.addEventListener("click", () => {
      const c = st.chains.find((x) => x.name === b.dataset.chainEdit);
      if (c) openChainDrawer(c);
    }));
    $$("[data-chain-clients]").forEach((b) => b.addEventListener("click", () => {
      const c = st.chains.find((x) => x.name === b.dataset.chainClients);
      if (c) openClientsDrawer(c);
    }));
    $$("[data-chain-del]").forEach((b) => b.addEventListener("click", async () => {
      const name = b.dataset.chainDel;
      if (!confirm(`确认删除链路「${name}」？`)) return;
      try {
        await api("DELETE", `/api/chains/${encodeURIComponent(name)}`);
        toast(`已删除链路 ${name}`);
        await refreshAll(true);
      } catch (e) { toast(e.message, "err"); }
    }));
  }

  function openChainDrawer(chain = null) {
    const st = APP.state;
    const nodes = st.nodes || [];
    if (!nodes.length) { toast("请先添加至少一台节点", "err"); return; }

    const isEdit = !!chain;
    const draft = {
      name: chain?.name || "",
      label: chain?.label || "",
      nodes: chain ? [...chain.nodes] : [nodes[0].name, nodes[Math.min(1, nodes.length - 1)].name].filter((v, i, a) => a.indexOf(v) === i),
      hops: chain ? [...chain.hops] : [],
      port: chain?.port || String(24000 + Math.floor(Math.random() * 6000)),
      svc: chain?.svc || "snell",
      entry_addr: chain?.entry_addr || "",
      mtu: chain?.mtu || "1280",
      dns: chain?.dns || "1.1.1.1, 8.8.8.8",
      snell_reuse: chain ? chain.snell_reuse : true,
      snell_tfo: chain ? chain.snell_tfo : false,
    };

    const syncHopsLength = () => {
      while (draft.hops.length < draft.nodes.length - 1) {
        const j = draft.hops.length;
        const ok = st.hop_matrix?.[draft.nodes[j]]?.[draft.nodes[j + 1]] || ["wg-tcp"];
        draft.hops.push(ok[0] || "wg-tcp");
      }
      draft.hops = draft.hops.slice(0, Math.max(0, draft.nodes.length - 1));
    };
    syncHopsLength();

    function renderBuilderBody() {
      const lastNode = nodes.find((x) => x.name === draft.nodes[draft.nodes.length - 1]);
      const availSvcs = [];
      if (lastNode?.exit_snell) availSvcs.push(["snell", `Snell v${lastNode.snell_ver}`]);
      if (lastNode?.exit_ss) availSvcs.push(["ss", "Shadowsocks 2022"]);
      if (lastNode?.exit_wg) availSvcs.push(["wg", "WireGuard UDP"]);
      if (lastNode?.exit_wgtcp) availSvcs.push(["wgtcp", "WG-TCP (FakeTCP)"]);
      if (availSvcs.length && !availSvcs.some((x) => x[0] === draft.svc)) draft.svc = availSvcs[0][0];

      const pathRows = draft.nodes.map((nn, idx) => {
        const nextN = draft.nodes[idx + 1];
        const hopOpts = nextN ? (st.hop_matrix?.[nn]?.[nextN] || []) : [];
        return `
          <div style="display:flex;align-items:center;gap:8px;margin-bottom:8px;">
            <span class="pill neutral num" style="min-width:52px;justify-content:center;">${idx === 0 ? "入口" : idx === draft.nodes.length - 1 ? "落地" : `第${idx + 1}跳`}</span>
            <select data-cb-node="${idx}" style="flex:1;">
              ${nodes.map((x) => `<option value="${esc(x.name)}"${x.name === nn ? " selected" : ""}>${esc(x.name)} (${esc(x.pub || x.lan || "无公网")})</option>`).join("")}
            </select>
            ${draft.nodes.length > 1 ? `<button type="button" class="btn btn-ghost btn-sm" data-cb-rem="${idx}">✕</button>` : ""}
          </div>
          ${idx < draft.nodes.length - 1 ? `
            <div style="display:flex;align-items:center;gap:8px;margin:0 ${draft.nodes.length > 1 ? "36px" : "0"} 10px 60px;">
              <span class="muted" style="font-size:12px;white-space:nowrap;">↓ 隧道协议:</span>
              <select data-cb-hop="${idx}" style="flex:1;height:30px;font-size:12px;">
                ${hopOpts.length
                  ? hopOpts.map((t) => `<option value="${esc(t)}"${draft.hops[idx] === t ? " selected" : ""}>${esc(HOP_LABELS[t])}</option>`).join("")
                  : `<option value="wg-tcp">⚠ 两节点间暂无可用跳协议</option>`}
              </select>
            </div>
          ` : ""}
        `;
      }).join("");

      $("#drawer-body").innerHTML = `
        <div class="section-label">基本信息</div>
        <div class="form-row-2">
          <div class="field"><label>链路代号 (英文)</label><input id="cb-name" type="text" value="${esc(draft.name)}" placeholder="如 hk_snell" ${isEdit ? "disabled" : ""} /></div>
          <div class="field"><label>显示名称 (Surge 节点名)</label><input id="cb-label" type="text" value="${esc(draft.label)}" placeholder="如 HK-IEPL-Snell" /></div>
        </div>

        <div class="section-label">可视化多跳路径编排</div>
        <div class="hop-builder-box">
          ${pathRows}
          ${draft.nodes.length < Math.min(6, nodes.length) ? `<button type="button" class="btn btn-sm" id="cb-add-hop">+ 增加中转 / 落地节点</button>` : ""}
        </div>

        <div class="section-label">入口与落地协议</div>
        <div class="form-row-2">
          <div class="field">
            <label>落地代理协议</label>
            <select id="cb-svc">
              ${availSvcs.length
                ? availSvcs.map(([v, l]) => `<option value="${v}"${draft.svc === v ? " selected" : ""}>${esc(l)}</option>`).join("")
                : `<option value="">⚠ 落地节点 ${esc(lastNode?.name || "")} 未开启任何落地服务</option>`}
            </select>
          </div>
          <div class="field">
            <label>入口监听端口 ${draft.nodes.length === 1 ? '<span class="field-hint">单机自动复用落地端口</span>' : ""}</label>
            <input id="cb-port" type="number" value="${esc(draft.port)}" ${draft.nodes.length === 1 ? "disabled" : ""} />
          </div>
        </div>

        <div class="field">
          <label>自定义入口域名 / IP <span class="field-hint">留空默认使用入口机公网 IP</span></label>
          <input id="cb-entry-addr" type="text" value="${esc(draft.entry_addr)}" placeholder="可选：如 hk.example.com" />
        </div>

        ${(draft.svc === "wg" || draft.svc === "wgtcp") ? `
          <div class="form-row-2">
            <div class="field"><label>客户端 MTU</label><input id="cb-mtu" type="number" value="${esc(draft.mtu)}" /></div>
            <div class="field"><label>客户端 DNS</label><input id="cb-dns" type="text" value="${esc(draft.dns)}" /></div>
          </div>
        ` : ""}

        ${draft.svc === "snell" ? `
          <div class="switch-row">
            <div class="info"><strong>Snell 连接复用 (reuse=true)</strong><span>推荐开启，减少握手延迟</span></div>
            <label class="switch"><input type="checkbox" id="cb-reuse"${draft.snell_reuse ? " checked" : ""}><span class="switch-track"></span></label>
          </div>
          <div class="switch-row">
            <div class="info"><strong>TCP Fast Open (tfo=true)</strong><span>需要客户端与服务端内核支持</span></div>
            <label class="switch"><input type="checkbox" id="cb-tfo"${draft.snell_tfo ? " checked" : ""}><span class="switch-track"></span></label>
          </div>
        ` : ""}
      `;

      // Bind live builder events
      const pullText = () => {
        draft.name = $("#cb-name")?.value ?? draft.name;
        draft.label = $("#cb-label")?.value ?? draft.label;
        draft.port = $("#cb-port")?.value ?? draft.port;
        draft.entry_addr = $("#cb-entry-addr")?.value ?? draft.entry_addr;
        draft.svc = $("#cb-svc")?.value ?? draft.svc;
        if ($("#cb-mtu")) draft.mtu = $("#cb-mtu").value;
        if ($("#cb-dns")) draft.dns = $("#cb-dns").value;
        if ($("#cb-reuse")) draft.snell_reuse = $("#cb-reuse").checked;
        if ($("#cb-tfo")) draft.snell_tfo = $("#cb-tfo").checked;
      };

      $$("[data-cb-node]").forEach((sel) => sel.addEventListener("change", () => {
        pullText();
        const i = Number(sel.dataset.cbNode);
        draft.nodes[i] = sel.value;
        // Re-select feasible hops
        for (let j = 0; j < draft.nodes.length - 1; j++) {
          const ok = st.hop_matrix?.[draft.nodes[j]]?.[draft.nodes[j + 1]] || [];
          if (ok.length && !ok.includes(draft.hops[j])) draft.hops[j] = ok[0];
        }
        renderBuilderBody();
      }));
      $$("[data-cb-hop]").forEach((sel) => sel.addEventListener("change", () => {
        draft.hops[Number(sel.dataset.cbHop)] = sel.value;
      }));
      $$("[data-cb-rem]").forEach((b) => b.addEventListener("click", () => {
        pullText();
        draft.nodes.splice(Number(b.dataset.cbRem), 1);
        syncHopsLength();
        renderBuilderBody();
      }));
      $("#cb-add-hop")?.addEventListener("click", () => {
        pullText();
        const unused = nodes.find((x) => !draft.nodes.includes(x.name));
        if (unused) {
          draft.nodes.push(unused.name);
          syncHopsLength();
          renderBuilderBody();
        }
      });
      $("#cb-svc")?.addEventListener("change", () => { pullText(); renderBuilderBody(); });
    }

    openDrawer(
      isEdit ? `编辑链路 · ${chain.label}` : "新建转发链路",
      "",
      `<button class="btn" id="cb-cancel">取消</button><button class="btn btn-primary" id="cb-save">${isEdit ? "保存链路" : "创建链路"}</button>`
    );
    renderBuilderBody();

    $("#cb-cancel").addEventListener("click", closeDrawer);
    $("#cb-save").addEventListener("click", async () => {
      const payload = {
        name: isEdit ? chain.name : $("#cb-name").value.trim(),
        label: $("#cb-label").value.trim(),
        nodes: draft.nodes,
        hops: draft.hops,
        port: $("#cb-port").value.trim(),
        svc: $("#cb-svc").value,
        entry_addr: $("#cb-entry-addr").value.trim(),
        mtu: $("#cb-mtu")?.value || draft.mtu,
        dns: $("#cb-dns")?.value || draft.dns,
        snell_reuse: $("#cb-reuse") ? $("#cb-reuse").checked : draft.snell_reuse,
        snell_tfo: $("#cb-tfo") ? $("#cb-tfo").checked : draft.snell_tfo,
      };
      try {
        if (isEdit) await api("PUT", `/api/chains/${encodeURIComponent(chain.name)}`, payload);
        else await api("POST", "/api/chains", payload);
        closeDrawer();
        toast(isEdit ? `链路 ${payload.label} 已更新` : `已创建链路 ${payload.label || payload.name}`);
        await refreshAll(true);
      } catch (e) { toast(e.message, "err"); }
    });
  }

  function openClientsDrawer(chain) {
    const renderBody = (ch) => `
      <p class="text-sec" style="margin-top:0;">为链路 <strong>${esc(ch.label)}</strong> 管理多设备独立 WireGuard 密钥与客户端内网 IP。</p>
      <div style="display:flex;gap:8px;margin-bottom:16px;">
        <input id="new-cli-name" type="text" placeholder="新设备名称（如 iphone / mac / ipad）" />
        <button class="btn btn-primary" id="btn-add-cli">添加设备</button>
      </div>
      <div class="kv-list">
        ${ch.clients.map((cl) => `
          <div class="kv-row" style="padding:10px 12px;background:var(--bg-card-subtle);border-radius:10px;border:1px solid var(--border-hairline);">
            <div>
              <strong>${esc(cl.name)}</strong>
              <div class="mono muted" style="font-size:11.5px;">${esc(cl.ip)}/32 · ${esc(cl.pub.slice(0, 18))}…</div>
            </div>
            <button class="btn btn-danger btn-sm" data-del-cli="${esc(cl.name)}" ${ch.clients.length <= 1 ? "disabled" : ""}>删除</button>
          </div>
        `).join("")}
      </div>
    `;

    openDrawer(`设备客户端管理 · ${chain.label}`, renderBody(chain), `<button class="btn" id="cli-close">完成</button>`);
    $("#cli-close").addEventListener("click", closeDrawer);

    const bindCliEvents = (ch) => {
      $("#btn-add-cli").addEventListener("click", async () => {
        const name = $("#new-cli-name").value.trim();
        if (!name) return;
        try {
          await api("POST", `/api/chains/${encodeURIComponent(ch.name)}/clients`, { name });
          toast(`已添加设备 ${name}，请记得同步部署`);
          await refreshAll(false);
          const updated = APP.state.chains.find((x) => x.name === ch.name);
          $("#drawer-body").innerHTML = renderBody(updated);
          bindCliEvents(updated);
        } catch (e) { toast(e.message, "err"); }
      });
      $$("[data-del-cli]").forEach((b) => b.addEventListener("click", async () => {
        const k = b.dataset.delCli;
        if (!confirm(`确认删除客户端「${k}」？`)) return;
        try {
          await api("DELETE", `/api/chains/${encodeURIComponent(ch.name)}/clients/${encodeURIComponent(k)}`);
          toast(`已删除设备 ${k}`);
          await refreshAll(false);
          const updated = APP.state.chains.find((x) => x.name === ch.name);
          $("#drawer-body").innerHTML = renderBody(updated);
          bindCliEvents(updated);
        } catch (e) { toast(e.message, "err"); }
      }));
    };
    bindCliEvents(chain);
  }

  // ========================================================================
  //  VIEW 5: Port Forwards
  // ========================================================================
  function renderForwards() {
    const st = APP.state;
    const fTel = APP.telemetry?.latest?.forwards || {};

    $("#view-root").innerHTML = `
      <div class="card">
        <div class="card-head">
          <div><h2 class="card-title">普通端口转发 <span class="card-sub">单机 iptables 转发 · 支持 DDNS 自动解析</span></h2></div>
          <button class="btn btn-primary" id="btn-add-fwd">+ 添加转发</button>
        </div>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr>
                <th>监听节点与端口</th>
                <th>协议</th>
                <th>转发目标</th>
                <th>实时速率</th>
                <th>累计流量</th>
                <th style="text-align:right;">操作</th>
              </tr>
            </thead>
            <tbody>
              ${st.forwards.length ? st.forwards.map((fw) => {
                const t = fTel[`${fw.node}:${fw.listen_port}`] || {};
                const pLbl = fw.proto === "both" ? "TCP+UDP" : fw.proto.toUpperCase();
                return `
                  <tr>
                    <td class="mono"><strong>${esc(fw.node)}</strong> :${esc(fw.listen_port)}</td>
                    <td><span class="pill blue">${esc(pLbl)}</span></td>
                    <td class="mono">${esc(fw.target_host)}:${esc(fw.target_port)}</td>
                    <td class="num">
                      <span style="color:var(--accent-emerald);font-weight:600;">↓ ${fmtBps(t.dn_bps)}</span>
                      <span class="muted" style="margin:0 5px;">/</span>
                      <span style="color:var(--accent-blue);">↑ ${fmtBps(t.up_bps)}</span>
                    </td>
                    <td class="num">↑ ${fmtBytes(t.up_bytes)} · ↓ ${fmtBytes(t.dn_bytes)}</td>
                    <td style="text-align:right;">
                      <button class="btn btn-danger btn-sm" data-fwd-del="${esc(fw.node)}|${esc(fw.listen_port)}">删除</button>
                    </td>
                  </tr>
                `;
              }).join("") : `<tr><td colspan="6"><div class="empty-state"><h4>暂无普通端口转发</h4><p>可在任意节点添加单机 iptables 转发规则</p></div></td></tr>`}
            </tbody>
          </table>
        </div>
      </div>
    `;

    $("#btn-add-fwd").addEventListener("click", openForwardDrawer);
    $$("[data-fwd-del]").forEach((b) => b.addEventListener("click", async () => {
      const [node, port] = b.dataset.fwdDel.split("|");
      if (!confirm(`确认删除转发 ${node}:${port}？`)) return;
      try {
        await api("DELETE", `/api/forwards/${encodeURIComponent(node)}/${encodeURIComponent(port)}`);
        toast("已删除端口转发");
        await refreshAll(true);
      } catch (e) { toast(e.message, "err"); }
    }));
  }

  function openForwardDrawer() {
    const nodes = APP.state?.nodes || [];
    if (!nodes.length) { toast("请先添加节点", "err"); return; }
    openDrawer(
      "添加普通端口转发",
      `
        <div class="field">
          <label>监听节点</label>
          <select id="fw-node">${nodes.map((n) => `<option value="${esc(n.name)}">${esc(n.name)} (${esc(n.pub || n.lan || "无公网")})</option>`).join("")}</select>
        </div>
        <div class="form-row-2">
          <div class="field">
            <label>转发协议</label>
            <select id="fw-proto">
              <option value="both">TCP + UDP</option>
              <option value="tcp">仅 TCP</option>
              <option value="udp">仅 UDP</option>
            </select>
          </div>
          <div class="field"><label>本机监听端口</label><input id="fw-lp" type="number" value="40001" /></div>
        </div>
        <div class="form-row-2">
          <div class="field"><label>目标 IP / 域名 (支持 DDNS)</label><input id="fw-th" type="text" placeholder="例 target.example.com" /></div>
          <div class="field"><label>目标端口</label><input id="fw-tp" type="number" value="443" /></div>
        </div>
      `,
      `<button class="btn" id="fw-cancel">取消</button><button class="btn btn-primary" id="fw-save">添加转发</button>`
    );
    $("#fw-cancel").addEventListener("click", closeDrawer);
    $("#fw-save").addEventListener("click", async () => {
      try {
        await api("POST", "/api/forwards", {
          node: $("#fw-node").value,
          proto: $("#fw-proto").value,
          listen_port: $("#fw-lp").value,
          target_host: $("#fw-th").value.trim(),
          target_port: $("#fw-tp").value,
        });
        closeDrawer();
        toast("已添加端口转发，同步部署后生效");
        await refreshAll(true);
      } catch (e) { toast(e.message, "err"); }
    });
  }

  // ========================================================================
  //  VIEW 6: Client Export Center + Offline Crisp SVG QR Codes
  // ========================================================================
  async function loadExports() {
    try {
      APP.exports = await api("GET", "/api/exports");
      if (APP.route === "exports") renderExports();
    } catch (e) { toast(e.message, "err"); }
  }

  function renderExports() {
    const ex = APP.exports;
    if (!ex) {
      $("#view-root").innerHTML = `<div class="card"><div class="empty-state"><h4>正在生成客户端配置与二维码…</h4></div></div>`;
      loadExports();
      return;
    }

    const tabs = [
      ["cards", "二维码 & 节点卡片"],
      ["surge_nodes", "Surge 节点片段"],
      ["surge_full", "完整 surge.conf"],
      ["uris", "URI & Base64 订阅"],
      ["wgtcp", "WG-TCP 客户端指南"],
    ];

    let bodyHtml = "";
    if (APP.exportTab === "cards") {
      const cards = [];
      for (const ch of ex.chains) {
        for (const en of ch.entries) {
          const cleanWgConf = (en.wg_conf || "").split("\n").filter((ln) => !ln.trim().startsWith("#")).join("\n").trim();
          const qrSource = en.uri || cleanWgConf;
          const svcBadge = { snell: "blue", ss: "cyan", wg: "green", wgtcp: "violet" }[ch.svc] || "neutral";
          cards.push(`
            <div class="qr-card">
              <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;">
                <div style="min-width:0;">
                  <strong class="truncate" style="display:block;font-size:14.5px;">${esc(en.name)}</strong>
                  <span class="mono muted" style="font-size:11.5px;">${esc(ch.endpoint)}</span>
                </div>
                <span class="pill ${svcBadge}">${esc(ch.svc.toUpperCase())}</span>
              </div>
              <div class="qr-frame">${qrSource ? QR.toSVG(qrSource) : ""}</div>
              ${ch.svc === "wgtcp" ? `<div class="muted" style="font-size:11.5px;text-align:center;">配合 Linux / OpenWrt 本地 phantun_client 使用</div>` : ""}
              <div style="display:flex;flex-wrap:wrap;gap:6px;justify-content:center;">
                ${en.uri ? `<button class="btn btn-primary btn-sm" data-copy-txt="${esc(en.uri)}">复制分享链接</button>` : ""}
                ${en.surge_snippet ? `<button class="btn btn-sm" data-copy-txt="${esc(en.surge_snippet)}">复制 Surge 片段</button>` : ""}
                ${en.wgtcp_guide ? `<button class="btn btn-primary btn-sm" data-copy-txt="${esc(en.wgtcp_guide)}">复制启动命令</button>` : ""}
                ${en.wg_conf ? `<button class="btn btn-sm" data-dl-name="${esc(en.filename)}" data-dl-txt="${esc(en.wg_conf)}">下载 .conf</button>` : ""}
              </div>
            </div>
          `);
        }
      }
      bodyHtml = cards.length
        ? `<div class="qr-grid">${cards.join("")}</div>`
        : `<div class="card"><div class="empty-state"><h4>暂无可导出的有效链路</h4></div></div>`;
    } else if (APP.exportTab === "surge_nodes") {
      bodyHtml = `
        <div class="card">
          <div class="card-head">
            <h2 class="card-title">Surge 节点片段 <span class="card-sub">直接粘贴到现有配置的 [Proxy] 与 [WireGuard] 段</span></h2>
            <button class="btn btn-primary btn-sm" id="exp-copy-sn">复制全部片段</button>
          </div>
          <div class="card-body"><div class="code-box">${esc(ex.surge_nodes)}</div></div>
        </div>
      `;
    } else if (APP.exportTab === "surge_full") {
      bodyHtml = `
        <div class="card">
          <div class="card-head">
            <h2 class="card-title">完整 Surge 配置文件 (surge.conf)</h2>
            <div style="display:flex;gap:8px;">
              <button class="btn btn-sm" id="exp-copy-sf">复制</button>
              <button class="btn btn-primary btn-sm" id="exp-dl-sf">下载 surge.conf</button>
            </div>
          </div>
          <div class="card-body"><div class="code-box">${esc(ex.surge_full)}</div></div>
        </div>
      `;
    } else if (APP.exportTab === "uris") {
      bodyHtml = `
        <div class="grid grid-2">
          <div class="card">
            <div class="card-head">
              <h2 class="card-title">分享链接 / 节点行</h2>
              <button class="btn btn-primary btn-sm" id="exp-copy-uri">复制全部</button>
            </div>
            <div class="card-body"><div class="code-box" style="white-space:pre-wrap;word-break:break-all;">${esc(ex.uris || "（暂无）")}</div></div>
          </div>
          <div class="card">
            <div class="card-head">
              <h2 class="card-title">Base64 通用订阅 (Sub-Store)</h2>
              <button class="btn btn-primary btn-sm" id="exp-copy-b64">复制 Base64</button>
            </div>
            <div class="card-body"><div class="code-box" style="white-space:pre-wrap;word-break:break-all;">${esc(ex.sub_b64 || "（暂无）")}</div></div>
          </div>
        </div>
      `;
    } else if (APP.exportTab === "wgtcp") {
      const wgtcpEntries = ex.chains.filter((c) => c.svc === "wgtcp").flatMap((c) => c.entries);
      bodyHtml = wgtcpEntries.length
        ? wgtcpEntries.map((en) => `
          <div class="card" style="margin-bottom:16px;">
            <div class="card-head">
              <h2 class="card-title">${esc(en.name)} <span class="pill violet">WG-TCP FakeTCP</span></h2>
              <div style="display:flex;gap:8px;">
                <button class="btn btn-sm" data-copy-txt="${esc(en.wgtcp_guide)}">复制启动命令</button>
                <button class="btn btn-primary btn-sm" data-dl-name="${esc(en.filename)}" data-dl-txt="${esc(en.wg_conf)}">下载 ${esc(en.filename)}</button>
              </div>
            </div>
            <div class="card-body">
              <div class="code-box" style="margin-bottom:12px;">${esc(en.wgtcp_guide)}</div>
              <div class="code-box">${esc(en.wg_conf)}</div>
            </div>
          </div>
        `).join("")
        : `<div class="card"><div class="empty-state"><h4>暂无 WG-TCP 落地链路</h4><p>若需在 Surge 中防 UDP QoS，推荐在节点间骨干链路使用 WG-TCP 伪装 + Snell / SS2022 落地。</p></div></div>`;
    }

    $("#view-root").innerHTML = `
      <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:16px;flex-wrap:wrap;gap:12px;">
        <div class="segmented" id="export-tabs">
          ${tabs.map(([id, lbl]) => `<button data-etab="${id}" class="${APP.exportTab === id ? "active" : ""}">${lbl}</button>`).join("")}
        </div>
        <button class="btn btn-sm" id="exp-reload">重新生成</button>
      </div>
      ${bodyHtml}
    `;

    $$("#export-tabs button").forEach((b) => b.addEventListener("click", () => { APP.exportTab = b.dataset.etab; renderExports(); }));
    $("#exp-reload").addEventListener("click", loadExports);
    $$("[data-copy-txt]").forEach((b) => b.addEventListener("click", () => copyText(b.dataset.copyTxt)));
    $$("[data-dl-txt]").forEach((b) => b.addEventListener("click", () => downloadText(b.dataset.dlName, b.dataset.dlTxt)));
    $("#exp-copy-sn")?.addEventListener("click", () => copyText(ex.surge_nodes, "已复制 Surge 节点片段"));
    $("#exp-copy-sf")?.addEventListener("click", () => copyText(ex.surge_full, "已复制完整 surge.conf"));
    $("#exp-dl-sf")?.addEventListener("click", () => downloadText("surge.conf", ex.surge_full));
    $("#exp-copy-uri")?.addEventListener("click", () => copyText(ex.uris, "已复制分享链接"));
    $("#exp-copy-b64")?.addEventListener("click", () => copyText(ex.sub_b64, "已复制 Base64 订阅"));
  }

  // ========================================================================
  //  Job Streaming Helpers (Shared by Deploy / Diagnostics / BBR)
  // ========================================================================
  function formatTerminalLines(lines) {
    if (!lines || !lines.length) return `<span class="muted">等待任务输出…</span>`;
    return lines.map((ln) => {
      const s = esc(ln);
      if (ln.includes("[✓]")) return `<div class="term-ok">${s}</div>`;
      if (ln.includes("[✗]") || ln.includes("失败") || ln.includes("错误")) return `<div class="term-err">${s}</div>`;
      if (ln.includes("[!]") || ln.includes("⚠")) return `<div class="term-warn">${s}</div>`;
      if (ln.includes("━━━")) return `<div class="term-head">${s}</div>`;
      if (ln.includes("[i]")) return `<div class="term-info">${s}</div>`;
      return `<div>${s || "&nbsp;"}</div>`;
    }).join("");
  }

  async function loadJobsList() {
    try {
      const res = await api("GET", "/api/jobs");
      APP.jobs = res.jobs || [];
      if (!APP.activeJobId && APP.jobs.length) {
        APP.activeJobId = APP.jobs[0].id;
        APP.activeJob = await api("GET", `/api/jobs/${APP.activeJobId}`);
      }
      renderActiveJobConsole();
    } catch { /* ignore */ }
  }

  async function runJob(kind, params) {
    try {
      const job = await api("POST", "/api/jobs", { kind, params });
      APP.activeJobId = job.id;
      APP.activeJob = job;
      toast(`已启动任务：${job.title}`, "info");
      renderActiveJobConsole();
      startJobPolling(job.id);
    } catch (e) { toast(e.message, "err"); }
  }

  function startJobPolling(jid) {
    if (APP.jobTimer) clearInterval(APP.jobTimer);
    APP.jobTimer = setInterval(async () => {
      try {
        const job = await api("GET", `/api/jobs/${jid}`);
        APP.activeJob = job;
        renderActiveJobConsole();
        if (job.status !== "running") {
          clearInterval(APP.jobTimer);
          APP.jobTimer = null;
          toast(job.status === "succeeded" ? `任务完成：${job.title}` : `任务失败：${job.title}`, job.status === "succeeded" ? "ok" : "err");
          await refreshAll(true);
        }
      } catch {
        clearInterval(APP.jobTimer);
        APP.jobTimer = null;
      }
    }, 650);
  }

  function renderActiveJobConsole() {
    const box = $("#job-console-output");
    const hdr = $("#job-console-status");
    if (!box) return;
    const j = APP.activeJob;
    if (!j) {
      box.innerHTML = `<span class="muted">点击上方按钮开始同步部署、链路测试或 BBR 调优，实时输出将在此滚动显示。</span>`;
      if (hdr) hdr.innerHTML = `<span class="pill neutral">空闲</span>`;
      return;
    }
    if (hdr) {
      const stCls = j.status === "running" ? "blue" : j.status === "succeeded" ? "green" : "red";
      const stTxt = j.status === "running" ? "执行中…" : j.status === "succeeded" ? "已完成" : "失败";
      hdr.innerHTML = `<span style="font-weight:600;margin-right:8px;">${esc(j.title)}</span><span class="pill ${stCls}">${stTxt}</span>`;
    }
    box.innerHTML = formatTerminalLines(j.output);
    box.scrollTop = box.scrollHeight;
  }

  // ========================================================================
  //  VIEW 7: Deploy & Cloud Firewall Checklist
  // ========================================================================
  function renderDeploy() {
    const st = APP.state;
    const allFwText = st.nodes.map((n) => {
      const rows = st.firewall?.[n.name] || [];
      return `=== ${n.name} (${n.pub || n.lan || "无公网"}) ===\n` + (rows.length ? rows.map((r) => `  ${r.proto.padEnd(8)} ${String(r.port).padEnd(7)} ${r.desc}`).join("\n") : "  无需放行入站端口");
    }).join("\n\n");

    $("#view-root").innerHTML = `
      <div class="card" style="margin-bottom:16px;">
        <div class="card-head">
          <div>
            <h2 class="card-title">节点配置同步状态</h2>
          </div>
          <button class="btn btn-primary" id="btn-deploy-all">一键同步全部节点</button>
        </div>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr><th>节点</th><th>管理模式</th><th>同步状态</th><th>入站放行端口</th><th style="text-align:right;">操作</th></tr>
            </thead>
            <tbody>
              ${st.nodes.map((n) => {
                const badge = n.sync_state === "synced" ? `<span class="pill green">已同步</span>`
                  : n.sync_state === "pending" ? `<span class="pill amber">有改动待同步</span>`
                    : `<span class="pill red">从未部署</span>`;
                return `
                  <tr>
                    <td><strong>${esc(n.name)}</strong> <span class="mono muted">${esc(n.pub || n.lan || "")}</span></td>
                    <td><span class="pill neutral">${MODE_LABELS[n.mode]}</span></td>
                    <td>${badge}</td>
                    <td class="num">${n.fw_count} 条规则</td>
                    <td style="text-align:right;">
                      <button class="btn btn-sm" data-dep-one="${esc(n.name)}">仅同步此节点</button>
                    </td>
                  </tr>
                `;
              }).join("")}
            </tbody>
          </table>
        </div>
      </div>

      <div class="card" style="margin-bottom:16px;">
        <div class="card-head">
          <h2 class="card-title">实时执行控制台</h2>
          <div id="job-console-status"></div>
        </div>
        <div class="card-body">
          <div id="job-console-output" class="terminal-box"></div>
        </div>
      </div>

      <div class="card">
        <div class="card-head">
          <h2 class="card-title">云防火墙 / 安全组放行清单 <span class="card-sub">请按此表在云厂商控制台放行对应端口</span></h2>
          <button class="btn btn-sm" id="btn-copy-fw">复制完整清单</button>
        </div>
        <div class="card-body">
          <div class="grid grid-2">
            ${st.nodes.map((n) => {
              const rows = st.firewall?.[n.name] || [];
              return `
                <div style="border:1px solid var(--border-hairline);border-radius:12px;overflow:hidden;">
                  <div style="padding:10px 14px;background:var(--bg-card-subtle);border-bottom:1px solid var(--border-hairline);display:flex;justify-content:space-between;align-items:center;">
                    <strong>${esc(n.name)}</strong>
                    <span class="mono muted" style="font-size:11.5px;">${esc(n.pub || n.lan || "无公网入口")}</span>
                  </div>
                  <div style="padding:10px 14px;">
                    ${rows.length ? rows.map((r) => `
                      <div style="display:flex;align-items:center;gap:8px;padding:6px 0;border-bottom:1px solid var(--border-hairline);font-size:12.5px;">
                        <span class="pill ${r.proto === "TCP" ? "violet" : r.proto === "UDP" ? "green" : "blue"} mono" style="min-width:66px;justify-content:center;">${esc(r.proto)}</span>
                        <strong class="mono num" style="min-width:52px;">${esc(r.port)}</strong>
                        <span class="text-sec" style="flex:1;">${esc(r.desc)}</span>
                      </div>
                    `).join("") : `<div class="muted" style="font-size:12.5px;padding:6px 0;">无需放行任何公网入站端口（纯主动连出节点）</div>`}
                  </div>
                </div>
              `;
            }).join("")}
          </div>
        </div>
      </div>
    `;

    $("#btn-deploy-all").addEventListener("click", () => runJob("deploy", {}));
    $$("[data-dep-one]").forEach((b) => b.addEventListener("click", () => runJob("deploy", { node: b.dataset.depOne })));
    $("#btn-copy-fw").addEventListener("click", () => copyText(allFwText, "已复制安全组放行清单"));
    renderActiveJobConsole();
  }

  // ========================================================================
  //  VIEW 8: Diagnostics & Chain Test
  // ========================================================================
  function renderDiagnostics() {
    const st = APP.state;
    $("#view-root").innerHTML = `
      <div class="grid grid-2" style="margin-bottom:16px;">
        <div class="card">
          <div class="card-body">
            <h3 style="margin:0 0 6px;font-size:15px;">端到端全链路实测 (wgr test)</h3>
            <p class="text-sec" style="margin:0 0 14px;font-size:12.5px;">逐跳验证 WireGuard 骨干隧道握手、WG-TCP FakeTCP 服务状态与每一条链路的入口→出口端到端连通性。</p>
            <button class="btn btn-primary" id="diag-run-test">立即运行全链路实测</button>
          </div>
        </div>
        <div class="card">
          <div class="card-body">
            <h3 style="margin:0 0 6px;font-size:15px;">单节点深度自检 (wgr check + _diag)</h3>
            <p class="text-sec" style="margin:0 0 14px;font-size:12.5px;">检查目标节点的内核转发、iptables 规则链、WireGuard 握手以及服务运行日志。</p>
            <div style="display:flex;gap:8px;">
              <select id="diag-node" style="flex:1;">
                ${st.nodes.map((n) => `<option value="${esc(n.name)}">${esc(n.name)} (${MODE_LABELS[n.mode]})</option>`).join("")}
              </select>
              <button class="btn" id="diag-run-node">执行自检</button>
            </div>
          </div>
        </div>
      </div>

      <div class="card">
        <div class="card-head">
          <h2 class="card-title">诊断输出终端</h2>
          <div id="job-console-status"></div>
        </div>
        <div class="card-body">
          <div id="job-console-output" class="terminal-box" style="min-height:280px;"></div>
        </div>
      </div>
    `;

    $("#diag-run-test").addEventListener("click", () => runJob("test", {}));
    $("#diag-run-node").addEventListener("click", () => runJob("node_check", { node: $("#diag-node").value }));
    renderActiveJobConsole();
  }

  // ========================================================================
  //  VIEW 9: BBR Smart Tuning Studio
  // ========================================================================
  function renderBBR() {
    const st = APP.state;
    const latest = APP.telemetry?.latest || {};

    $("#view-root").innerHTML = `
      <div class="card" style="margin-bottom:16px;">
        <div class="card-head">
          <h2 class="card-title">全网节点 BBR 与队列调度矩阵</h2>
          <button class="btn btn-danger btn-sm" id="bbr-rollback-all">全部节点回滚默认参数</button>
        </div>
        <div class="table-wrap">
          <table class="data-table">
            <thead>
              <tr>
                <th>节点</th>
                <th>内核版本</th>
                <th>BBR 版本</th>
                <th>当前拥塞算法</th>
                <th>实时队列 (qdisc)</th>
                <th>已应用方案</th>
                <th>硬件规格</th>
                <th style="text-align:right;">快捷回滚</th>
              </tr>
            </thead>
            <tbody>
              ${st.nodes.map((n) => {
                const b = latest.nodes?.[n.name]?.bbr || {};
                return `
                  <tr>
                    <td><strong>${esc(n.name)}</strong></td>
                    <td class="mono" style="font-size:12px;">${esc(b.kernel || "-")}</td>
                    <td><span class="pill ${b.ver === "bbr3" ? "violet" : b.ver ? "green" : "neutral"} mono">${esc(b.ver || "-")}</span></td>
                    <td><span class="pill blue mono">${esc(b.cca || "-")}</span></td>
                    <td><span class="pill cyan mono">${esc(b.qdisc || "-")}</span></td>
                    <td><span class="pill neutral">${esc(n.bbr_profile || b.profile || "未调优")}</span></td>
                    <td class="num muted">${b.cpus ? `${b.cpus}C · ${Math.round((b.mem_mb || 0) / 1024 * 10) / 10} GB` : "-"}</td>
                    <td style="text-align:right;"><button class="btn btn-sm" data-bbr-rb="${esc(n.name)}">回滚</button></td>
                  </tr>
                `;
              }).join("")}
            </tbody>
          </table>
        </div>
      </div>

      <div class="grid grid-2" style="margin-bottom:16px;">
        <div class="card">
          <div class="card-head"><h2 class="card-title">BDP 智能参数调优下发</h2></div>
          <div class="card-body">
            <div class="form-row-2">
              <div class="field">
                <label>目标节点</label>
                <select id="bbr-target">
                  <option value="all">全部节点 (all)</option>
                  ${st.nodes.map((n) => `<option value="${esc(n.name)}">${esc(n.name)}</option>`).join("")}
                </select>
              </div>
              <div class="field">
                <label>调优方案</label>
                <select id="bbr-profile">
                  <option value="auto">auto · 智能 BDP 自适应</option>
                  <option value="highspeed">highspeed · 大带宽长距离 (高缓冲)</option>
                  <option value="balanced">balanced · 均衡低抖动</option>
                  <option value="cake">cake · BBR + CAKE 抗缓冲膨胀</option>
                  <option value="fq_codel">fq_codel · 低延迟队列</option>
                </select>
              </div>
            </div>
            <div class="form-row-2">
              <div class="field"><label>典型链路 RTT (ms)</label><input id="bbr-rtt" type="number" value="60" /></div>
              <div class="field"><label>目标带宽 (Mbps)</label><input id="bbr-bw" type="number" value="500" /></div>
            </div>
            <button class="btn btn-primary" id="bbr-apply-btn">应用并持久化调优方案</button>
          </div>
        </div>

        <div class="card">
          <div class="card-head"><h2 class="card-title">上下行双向实测自动优选</h2></div>
          <div class="card-body">
            <p class="text-sec" style="margin:0 0 14px;font-size:12.5px;">自动依次测试 balanced / highspeed / cake / fq_codel 多组参数，综合上下行吞吐、RTT 与 TCP 重传率自动锁定最优方案。</p>
            <div class="form-row-2">
              <div class="field">
                <label>主测节点</label>
                <select id="bbr-node-a">
                  ${st.nodes.map((n) => `<option value="${esc(n.name)}">${esc(n.name)}</option>`).join("")}
                </select>
              </div>
              <div class="field">
                <label>对端测速目标</label>
                <select id="bbr-node-b">
                  <option value="--public">公网基准测速 (--public)</option>
                  ${st.nodes.map((n) => `<option value="${esc(n.name)}">对端节点 · ${esc(n.name)}</option>`).join("")}
                </select>
              </div>
            </div>
            <button class="btn btn-primary" id="bbr-bench-btn">启动多方案实测择优</button>
          </div>
        </div>
      </div>

      <div class="card">
        <div class="card-head">
          <h2 class="card-title">BBR 调优与测速日志</h2>
          <div id="job-console-status"></div>
        </div>
        <div class="card-body">
          <div id="job-console-output" class="terminal-box"></div>
        </div>
      </div>
    `;

    $("#bbr-apply-btn").addEventListener("click", () => runJob("bbr_apply", {
      target: $("#bbr-target").value,
      profile: $("#bbr-profile").value,
      rtt: $("#bbr-rtt").value,
      bw: $("#bbr-bw").value,
      cca: "bbr",
      qdisc: "",
    }));
    $("#bbr-bench-btn").addEventListener("click", () => runJob("bbr_bench", {
      node_a: $("#bbr-node-a").value,
      node_b: $("#bbr-node-b").value,
    }));
    $("#bbr-rollback-all").addEventListener("click", () => {
      if (confirm("确认将全部节点的内核网络参数回滚到调优前状态？")) runJob("bbr_rollback", { target: "all" });
    });
    $$("[data-bbr-rb]").forEach((b) => b.addEventListener("click", () => {
      if (confirm(`确认回滚节点 ${b.dataset.bbrRb} 的 BBR 参数？`)) runJob("bbr_rollback", { target: b.dataset.bbrRb });
    }));
    renderActiveJobConsole();
  }

  // ========================================================================
  //  VIEW 10: Settings & Security
  // ========================================================================
  function renderSettings() {
    const st = APP.state;
    $("#view-root").innerHTML = `
      <div class="grid grid-2">
        <div class="card">
          <div class="card-head"><h2 class="card-title">控制台安全与访问信息</h2></div>
          <div class="card-body">
            <div class="kv-list" style="margin-top:0;">
              <div class="kv-row"><span class="k">控制端主机</span><span class="v mono">${esc(st.hostname)}</span></div>
              <div class="kv-row"><span class="k">系统版本</span><span class="v mono">v${esc(st.version)}</span></div>
              <div class="kv-row"><span class="k">传输保护</span><span class="v">${APP.tls ? '<span class="pill green">HTTPS TLS 1.2+</span>' : '<span class="pill blue">本地环回 / SSH 隧道</span>'}</span></div>
              <div class="kv-row"><span class="k">被控端接入服务</span><span class="v mono">${st.server.enabled ? `${esc(st.server.host)}:${esc(st.server.port)}` : "未启用"}</span></div>
              <div class="kv-row"><span class="k">当前界面外观</span><span class="v">${APP.theme === "dark" ? "UniFi Pro 深色" : "Surge macOS 浅色"}</span></div>
            </div>
            <div style="display:flex;flex-wrap:wrap;gap:10px;margin-top:18px;">
              <a class="btn btn-primary" href="/api/backup" download>下载拓扑数据备份 (.tar.gz)</a>
              <button class="btn" id="set-toggle-theme">切换浅色 / 深色模式</button>
              <button class="btn btn-danger" id="set-logout">退出登录</button>
            </div>
          </div>
        </div>

        <div class="card">
          <div class="card-head"><h2 class="card-title">修改控制台登录密码</h2></div>
          <div class="card-body">
            <form id="pw-form">
              <div class="field"><label>当前密码</label><input id="pw-old" type="password" required /></div>
              <div class="field"><label>新密码 <span class="field-hint">至少 8 位</span></label><input id="pw-new" type="password" minlength="8" required /></div>
              <div class="field"><label>确认新密码</label><input id="pw-new2" type="password" minlength="8" required /></div>
              <button type="submit" class="btn btn-primary">更新密码 (PBKDF2-SHA256)</button>
            </form>
          </div>
        </div>
      </div>
    `;

    $("#set-toggle-theme").addEventListener("click", () => {
      applyTheme(APP.theme === "dark" ? "light" : "dark");
      renderSettings();
    });
    $("#set-logout").addEventListener("click", async () => {
      try { await api("POST", "/api/auth/logout", {}); } catch { /* ignore */ }
      APP.csrf = "";
      showLogin();
    });
    $("#pw-form").addEventListener("submit", async (e) => {
      e.preventDefault();
      const o = $("#pw-old").value, n1 = $("#pw-new").value, n2 = $("#pw-new2").value;
      if (n1 !== n2) { toast("两次输入的新密码不一致", "err"); return; }
      try {
        await api("POST", "/api/auth/password", { old_password: o, new_password: n1 });
        $("#pw-form").reset();
        toast("控制台密码已更新");
      } catch (err) { toast(err.message, "err"); }
    });
  }

  // ========================================================================
  //  Bootstrap
  // ========================================================================
  async function boot() {
    applyTheme(APP.theme);

    // Navigation
    $$(".nav-item").forEach((btn) => btn.addEventListener("click", () => navigate(btn.dataset.route)));
    $("#btn-theme").addEventListener("click", () => applyTheme(APP.theme === "dark" ? "light" : "dark"));
    $("#btn-refresh").addEventListener("click", () => { refreshAll(true); toast("已刷新实时数据", "info"); });
    $("#topbar-dirty").addEventListener("click", () => { navigate("deploy"); runJob("deploy", {}); });
    $("#drawer-close").addEventListener("click", closeDrawer);
    $("#drawer-backdrop").addEventListener("click", closeDrawer);
    window.addEventListener("keydown", (e) => { if (e.key === "Escape" && APP.drawerOpen) closeDrawer(); });
    window.addEventListener("resize", () => { if (APP.route === "dashboard") drawTrafficChart(); });

    // Login form
    $("#login-form").addEventListener("submit", async (e) => {
      e.preventDefault();
      const pw = $("#login-password").value;
      const errBox = $("#login-error");
      errBox.classList.add("hidden");
      try {
        const res = await api("POST", "/api/auth/login", { password: pw });
        APP.csrf = res.csrf || "";
        APP.demo = !!res.demo;
        $("#login-password").value = "";
        showApp();
      } catch (err) {
        errBox.textContent = err.message || "登录失败";
        errBox.classList.remove("hidden");
      }
    });

    // Check current auth session
    try {
      const me = await fetch("/api/auth/me", { credentials: "same-origin" }).then((r) => r.json());
      APP.version = me.version || APP.version;
      APP.demo = !!me.demo;
      APP.tls = !!me.tls;
      if (me.authenticated) {
        APP.csrf = me.csrf || "";
        showApp();
      } else {
        showLogin();
      }
    } catch {
      showLogin();
    }
  }

  document.addEventListener("DOMContentLoaded", boot);
})();
