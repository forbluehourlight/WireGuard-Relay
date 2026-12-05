/* ==========================================================================
   WireGuard-Relay Web Control Panel — Frontend SPA (Zero External Dependencies)
   - Smooth HiDPI Canvas Spline Traffic Chart
   - Interactive Zoom/Pan SVG Network Topology + Inspector
   - Pure-JS ISO/IEC 18004 SVG QR Code Generator (Offline Byte Mode v1–v15)
   - Dual Minimalist Theme Engine (Halftone Cyan Default + Woodland Sage)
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

  const PALETTES = {
    unifi: {
      id: "unifi",
      name: "云网标准",
      en: "UniFi Enterprise",
      isDefault: true,
      desc: "企业级网络控制台标准配色 · 浅色净灰白 · 深色曜石炭灰",
      lightSwatches: ["#FFFFFF", "#F4F5F6", "#00B578", "#006FFF", "#212327"],
      darkSwatches: ["#F4F5F7", "#006FFF", "#10C988", "#212327", "#131416"],
      meta: { light: "#F4F5F6", dark: "#131416" },
      chart: {
        light: {
          dotFill: "#FFFFFF",
          rxTop: "rgba(0, 111, 255, 0.18)", rxMid: "rgba(0, 111, 255, 0.03)",
          txTop: "rgba(115, 92, 232, 0.14)", txMid: "rgba(115, 92, 232, 0.02)",
        },
        dark: {
          dotFill: "#1C1E22",
          rxTop: "rgba(43, 132, 255, 0.24)", rxMid: "rgba(43, 132, 255, 0.04)",
          txTop: "rgba(149, 125, 255, 0.19)", txMid: "rgba(149, 125, 255, 0.03)",
        },
      },
      hops: {
        light: { "wg-tcp": "#6852E5", wg: "#00A870", "direct-lan": "#D98200", direct: "#008EC9" },
        dark:  { "wg-tcp": "#957DFF", wg: "#10C988", "direct-lan": "#F5A524", direct: "#32B3EB" },
      },
      topo: {
        light: {
          nodeTop: "#FFFFFF", nodeTopOp: "1", nodeBot: "#FAFBFD", nodeBotOp: "1",
          pillTop: "#FFFFFF", pillBot: "#F6F7F9",
          rim: "rgba(255,255,255,0.95)", outerStroke: "#DCE0E6",
          selectStroke: "#006FFF", shadow: "#181D24", shadowOp: "0.07",
          neutralEdge: "rgba(128,136,147,0.52)",
          online: "#00B578", manual: "#D98200", offline: "#E03542",
        },
        dark: {
          nodeTop: "#212429", nodeTopOp: "1", nodeBot: "#1B1D21", nodeBotOp: "1",
          pillTop: "#23262C", pillBot: "#1B1E23",
          rim: "rgba(255,255,255,0.06)", outerStroke: "#32363E",
          selectStroke: "#2B84FF", shadow: "#000000", shadowOp: "0.42",
          neutralEdge: "rgba(161,167,179,0.42)",
          online: "#10C988", manual: "#F5A524", offline: "#F45B69",
        },
      },
      qrInk: "#212327",
    },
    halftone: {
      id: "halftone",
      name: "青岚网点",
      en: "Halftone Cyan",
      isDefault: false,
      desc: "浅色 Halftone Cyan · 深色 Night Halftone · 极简半调网点质感",
      lightSwatches: ["#FFFFFF", "#EEF6FF", "#FF5CAE", "#00A3D9", "#0B3D91"],
      darkSwatches: ["#D9FBFF", "#47C6FF", "#1F3FFF", "#0F121B", "#08090C"],
      meta: { light: "#EEF6FF", dark: "#08090C" },
      chart: {
        light: {
          dotFill: "#FFFFFF",
          rxTop: "rgba(0, 163, 217, 0.20)", rxMid: "rgba(0, 163, 217, 0.04)",
          txTop: "rgba(255, 92, 174, 0.16)", txMid: "rgba(255, 92, 174, 0.03)",
        },
        dark: {
          dotFill: "#08090C",
          rxTop: "rgba(71, 198, 255, 0.24)", rxMid: "rgba(71, 198, 255, 0.05)",
          txTop: "rgba(31, 63, 255, 0.26)", txMid: "rgba(31, 63, 255, 0.05)",
        },
      },
      hops: {
        light: { "wg-tcp": "#CC3B85", wg: "#008EC2", "direct-lan": "#0B3D91", direct: "#3676B8" },
        dark:  { "wg-tcp": "#7896FF", wg: "#47C6FF", "direct-lan": "#8AE4FF", direct: "#3E9EE0" },
      },
      topo: {
        light: {
          nodeTop: "#FFFFFF", nodeTopOp: "0.96", nodeBot: "#F2F8FF", nodeBotOp: "0.92",
          pillTop: "#FFFFFF", pillBot: "#EEF6FF",
          rim: "rgba(255,255,255,0.96)", outerStroke: "rgba(11,61,145,0.22)",
          selectStroke: "#0B3D91", shadow: "#0B3D91", shadowOp: "0.08",
          neutralEdge: "rgba(11,61,145,0.34)",
          online: "#00A3D9", manual: "#CC3B85", offline: "#D63A59",
        },
        dark: {
          nodeTop: "#141927", nodeTopOp: "0.94", nodeBot: "#0D1019", nodeBotOp: "0.92",
          pillTop: "#141A29", pillBot: "#0E121D",
          rim: "rgba(217,251,255,0.14)", outerStroke: "rgba(71,198,255,0.28)",
          selectStroke: "#47C6FF", shadow: "#000000", shadowOp: "0.46",
          neutralEdge: "rgba(141,166,196,0.40)",
          online: "#47C6FF", manual: "#7896FF", offline: "#FF6B8A",
        },
      },
      qrInk: "#0B3D91",
    },
    woodland: {
      id: "woodland",
      name: "松瓷等高",
      en: "Woodland Sage",
      isDefault: false,
      desc: "浅色 Sage Porcelain · 深色 Woodland Green · 静谧等高线质感",
      lightSwatches: ["#EDEED7", "#CEDBCB", "#A3B7A7", "#748E7C", "#AB9C7A"],
      darkSwatches: ["#0B1514", "#1D3228", "#385841", "#699B7A", "#A1AB74"],
      meta: { light: "#EDEED7", dark: "#0B1514" },
      chart: {
        light: {
          dotFill: "#F7F8EE",
          rxTop: "rgba(116, 142, 124, 0.20)", rxMid: "rgba(116, 142, 124, 0.05)",
          txTop: "rgba(171, 156, 122, 0.18)", txMid: "rgba(171, 156, 122, 0.04)",
        },
        dark: {
          dotFill: "#0B1514",
          rxTop: "rgba(105, 155, 122, 0.24)", rxMid: "rgba(105, 155, 122, 0.06)",
          txTop: "rgba(161, 171, 116, 0.20)", txMid: "rgba(161, 171, 116, 0.04)",
        },
      },
      hops: {
        light: { "wg-tcp": "#8D7C5A", wg: "#4B6E58", "direct-lan": "#AB9C7A", direct: "#748E7C" },
        dark:  { "wg-tcp": "#A1AB74", wg: "#699B7A", "direct-lan": "#B8BA88", direct: "#88AA94" },
      },
      topo: {
        light: {
          nodeTop: "#F8F9F1", nodeTopOp: "0.95", nodeBot: "#EDF0E2", nodeBotOp: "0.90",
          pillTop: "#FAFBF4", pillBot: "#EEF1E3",
          rim: "rgba(255,255,250,0.88)", outerStroke: "rgba(116,142,124,0.32)",
          selectStroke: "#1D3228", shadow: "#14221D", shadowOp: "0.08",
          neutralEdge: "rgba(116,142,124,0.48)",
          online: "#4B6E58", manual: "#AB9C7A", offline: "#A8544B",
        },
        dark: {
          nodeTop: "#233B2F", nodeTopOp: "0.92", nodeBot: "#172921", nodeBotOp: "0.88",
          pillTop: "#1F352B", pillBot: "#15251E",
          rim: "rgba(237,238,215,0.14)", outerStroke: "rgba(105,155,122,0.30)",
          selectStroke: "#A1AB74", shadow: "#000000", shadowOp: "0.38",
          neutralEdge: "rgba(163,183,167,0.45)",
          online: "#699B7A", manual: "#A1AB74", offline: "#D47A70",
        },
      },
      qrInk: "#0B1514",
    },
  };
  const PALETTE_ORDER = ["unifi", "halftone", "woodland"];
  const PALETTE_STORAGE_KEY = "wgr-palette-v2";

  function getPalette(id = APP.palette) {
    return PALETTES[id] || PALETTES.unifi;
  }

  function hopColor(type, isDark) {
    const map = getPalette().hops[isDark ? "dark" : "light"];
    return map[type] || map.wg;
  }

  const savedPalette = localStorage.getItem(PALETTE_STORAGE_KEY);
  const APP = {
    csrf: "",
    demo: false,
    tls: false,
    domain: "",
    proxyMode: "",
    version: "1.6.4",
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
    topoInspectorOpen: false,
    topoShowIps: false,
    topoUserAdjusted: false,
    topoBounds: null,
    topoAbort: null,
    topoInited: false,
    pollTimer: null,
    jobTimer: null,
    drawerOpen: false,
    mobileMenuOpen: false,
    palette: PALETTES[savedPalette] ? savedPalette : "unifi",
    theme: localStorage.getItem("wgr-theme") === "dark" ? "dark" : "light",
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
      return `<svg viewBox="0 0 ${dim} ${dim}" xmlns="http://www.w3.org/2000/svg" shape-rendering="crispEdges"><rect width="${dim}" height="${dim}" fill="#fff"/><path d="${d}" fill="${getPalette().qrInk}"/></svg>`;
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
  //  Theme, Palette & Shell Controls
  // ========================================================================
  function syncMetaThemeColor() {
    const metaTheme = $("#meta-theme-color");
    if (!metaTheme) return;
    const p = getPalette();
    metaTheme.setAttribute("content", APP.theme === "dark" ? p.meta.dark : p.meta.light);
  }

  function applyPalette(paletteId, notify = false, persist = true) {
    const next = PALETTES[paletteId] ? paletteId : "unifi";
    APP.palette = next;
    document.documentElement.setAttribute("data-palette", next);
    if (persist) localStorage.setItem(PALETTE_STORAGE_KEY, next);
    syncMetaThemeColor();
    if (APP.route === "dashboard") drawTrafficChart();
    if (APP.route === "topology") renderTopology();
    if (APP.route === "exports" && APP.exports) renderExports();
    if (APP.route === "settings") renderSettings();
    if (notify) toast(`已切换主题：${PALETTES[next].name} (${PALETTES[next].en})`, "info");
  }

  function applyTheme(theme) {
    APP.theme = theme === "dark" ? "dark" : "light";
    document.documentElement.setAttribute("data-theme", APP.theme);
    localStorage.setItem("wgr-theme", APP.theme);
    syncMetaThemeColor();
    const icon = $("#theme-icon");
    if (icon) {
      icon.innerHTML = APP.theme === "dark"
        ? `<circle cx="12" cy="12" r="5"/><line x1="12" y1="1" x2="12" y2="3"/><line x1="12" y1="21" x2="12" y2="23"/><line x1="4.22" y1="4.22" x2="5.64" y2="5.64"/><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"/><line x1="1" y1="12" x2="3" y2="12"/><line x1="21" y1="12" x2="23" y2="12"/><line x1="4.22" y1="19.78" x2="5.64" y2="18.36"/><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"/>`
        : `<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/>`;
    }
    if (APP.route === "dashboard") drawTrafficChart();
    if (APP.route === "topology") renderTopology();
    if (APP.route === "settings") renderSettings();
  }

  function openMobileMenu() {
    $("#sidebar").classList.add("mobile-open");
    $("#sidebar-backdrop").classList.add("open");
    APP.mobileMenuOpen = true;
  }

  function closeMobileMenu() {
    $("#sidebar").classList.remove("mobile-open");
    $("#sidebar-backdrop").classList.remove("open");
    APP.mobileMenuOpen = false;
  }

  function showLogin() {
    stopPolling();
    closeMobileMenu();
    $("#app-shell").classList.add("hidden");
    $("#login-shell").classList.remove("hidden");
    $("#login-ver").textContent = `WireGuard-Relay v${APP.version}`;
    const proxyLbl = APP.domain ? `反向代理 · ${APP.domain}` : (APP.tls ? "HTTPS TLS 加密保护" : "本地预览模式");
    $("#login-tls").textContent = proxyLbl;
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
      } else if (APP.route === "deploy" && !APP.jobTimer) {
        const hasPending = (APP.state?.nodes || []).some((n) => n.sync_state !== "synced");
        if (hasPending) {
          const st = await api("GET", "/api/state");
          APP.state = st;
          updateChrome();
          renderDeploy();
        }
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
    $("#tab-dirty-dot")?.classList.toggle("hidden", !st.dirty);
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
    closeMobileMenu();
    $("#page-title").textContent = ROUTE_TITLES[route];
    $$(".nav-item").forEach((b) => b.classList.toggle("active", b.dataset.route === route));
    const primaryTabs = ["dashboard", "topology", "nodes", "chains"];
    $$("#mobile-tabbar .tab-item").forEach((b) => {
      const t = b.dataset.tab;
      const act = primaryTabs.includes(route) ? t === route : t === "__more__";
      b.classList.toggle("active", act);
    });
    const vp = $("#viewport");
    if (vp) vp.scrollTop = 0;
    if (route === "topology") {
      APP.topoUserAdjusted = false;
      APP.topoInspectorOpen = false;
    }
    renderCurrentView();
    const root = $("#view-root");
    if (root) {
      root.classList.remove("view-enter");
      void root.offsetWidth;
      root.classList.add("view-enter");
    }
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

    const nodePct = sum.nodes_total ? Math.round(((sum.nodes_online || 0) / sum.nodes_total) * 100) : 0;
    const chainPct = sum.chains_total ? Math.round(((sum.chains_healthy || 0) / sum.chains_total) * 100) : 0;
    const liveTot = (sum.dn_bps || 0) + (sum.up_bps || 0);
    const liveRxPct = liveTot > 0 ? Math.max(4, Math.min(96, Math.round(((sum.dn_bps || 0) / liveTot) * 100))) : 50;
    const byteTot = (sum.dn_bytes || 0) + (sum.up_bytes || 0);
    const byteRxPct = byteTot > 0 ? Math.max(4, Math.min(96, Math.round(((sum.dn_bytes || 0) / byteTot) * 100))) : 50;

    $("#view-root").innerHTML = `
      <div class="grid grid-4" style="margin-bottom:16px;">
        <div class="kpi-card">
          <div class="kpi-top">
            <span>在线节点</span>
            <span class="kpi-icon emerald"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="6.5" rx="1.5"/><rect x="3" y="13.5" width="18" height="6.5" rx="1.5"/><circle cx="6.75" cy="7.25" r="0.9" fill="currentColor" stroke="none"/><circle cx="6.75" cy="16.75" r="0.9" fill="currentColor" stroke="none"/><path d="M13.5 7.25h4M13.5 16.75h4"/></svg></span>
          </div>
          <div class="kpi-val num" id="kpi-nodes">${sum.nodes_online} <small>/ ${sum.nodes_total}</small></div>
          <div class="kpi-bar"><i class="kpi-bar-seg emerald" id="kpi-nodes-bar" style="width:${nodePct}%;"></i></div>
          <div class="kpi-foot"><span>骨干隧道活跃</span><span class="num" id="kpi-tunnels">${sum.tunnels_up} / ${sum.tunnels_total}</span></div>
        </div>

        <div class="kpi-card">
          <div class="kpi-top">
            <span>健康链路</span>
            <span class="kpi-icon violet"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><circle cx="5" cy="12" r="2.2"/><circle cx="19" cy="6.5" r="2.2"/><circle cx="19" cy="17.5" r="2.2"/><path d="M7.2 11.2L16.8 7.3M7.2 12.8l9.6 3.9"/></svg></span>
          </div>
          <div class="kpi-val num" id="kpi-chains">${sum.chains_healthy} <small>/ ${sum.chains_total}</small></div>
          <div class="kpi-bar"><i class="kpi-bar-seg emerald" id="kpi-chains-bar" style="width:${chainPct}%;"></i></div>
          <div class="kpi-foot"><span>普通端口转发</span><span class="num">${st.forwards.length} 条</span></div>
        </div>

        <div class="kpi-card">
          <div class="kpi-top">
            <span>实时下行吞吐</span>
            <span class="kpi-icon blue"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M12 4.5v14"/><path d="M7 13.5l5 5 5-5"/></svg></span>
          </div>
          <div class="kpi-val num" style="color:var(--chart-rx);" id="kpi-dn">${fmtBps(sum.dn_bps)}</div>
          <div class="kpi-bar"><i class="kpi-bar-seg rx" id="kpi-live-rx-bar" style="width:${liveRxPct}%;"></i><i class="kpi-bar-seg tx" id="kpi-live-tx-bar" style="width:${100 - liveRxPct}%;"></i></div>
          <div class="kpi-foot"><span>实时上行</span><span class="num" style="color:var(--chart-tx);font-weight:600;" id="kpi-up">↑ ${fmtBps(sum.up_bps)}</span></div>
        </div>

        <div class="kpi-card">
          <div class="kpi-top">
            <span>累计转发流量</span>
            <span class="kpi-icon blue"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M4 19.5h16"/><path d="M7.5 16v-4.5"/><path d="M12 16V7.5"/><path d="M16.5 16v-6.5"/></svg></span>
          </div>
          <div class="kpi-val num" id="kpi-total">${fmtBytes((sum.up_bytes || 0) + (sum.dn_bytes || 0))}</div>
          <div class="kpi-bar"><i class="kpi-bar-seg rx" id="kpi-tot-rx-bar" style="width:${byteRxPct}%;"></i><i class="kpi-bar-seg tx" id="kpi-tot-tx-bar" style="width:${100 - byteRxPct}%;"></i></div>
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
            <div class="chart-metrics">
              <div class="chart-metric-group">
                <div class="chart-metric">
                  <i class="chart-metric-bar rx"></i>
                  <div class="chart-metric-meta">
                    <span class="chart-metric-lbl">下行速率 (RX)</span>
                    <span class="chart-metric-val num"><span id="chart-live-rx">${fmtBps(sum.dn_bps)}</span><small id="chart-peak-rx">峰值 --</small></span>
                  </div>
                </div>
                <div class="chart-metric">
                  <i class="chart-metric-bar tx"></i>
                  <div class="chart-metric-meta">
                    <span class="chart-metric-lbl">上行速率 (TX)</span>
                    <span class="chart-metric-val num"><span id="chart-live-tx">${fmtBps(sum.up_bps)}</span><small id="chart-peak-tx">峰值 --</small></span>
                  </div>
                </div>
              </div>
              <span class="muted num" style="font-size:11.5px;white-space:nowrap;" id="chart-peak">采样 2.5s</span>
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

    const setW = (id, pct) => { const el = document.getElementById(id); if (el) el.style.width = `${pct}%`; };
    const nTot = sum.nodes_total ?? st.nodes.length;
    const cTot = sum.chains_total ?? st.chains.length;
    setW("kpi-nodes-bar", nTot ? Math.round(((sum.nodes_online || 0) / nTot) * 100) : 0);
    setW("kpi-chains-bar", cTot ? Math.round(((sum.chains_healthy || 0) / cTot) * 100) : 0);
    const lTot = (sum.dn_bps || 0) + (sum.up_bps || 0);
    const lRx = lTot > 0 ? Math.max(4, Math.min(96, Math.round(((sum.dn_bps || 0) / lTot) * 100))) : 50;
    setW("kpi-live-rx-bar", lRx);
    setW("kpi-live-tx-bar", 100 - lRx);
    const bTot = (sum.dn_bytes || 0) + (sum.up_bytes || 0);
    const bRx = bTot > 0 ? Math.max(4, Math.min(96, Math.round(((sum.dn_bytes || 0) / bTot) * 100))) : 50;
    setW("kpi-tot-rx-bar", bRx);
    setW("kpi-tot-tx-bar", 100 - bRx);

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
              <td data-mobile="head">
                <div>
                  <div style="font-weight:650;">${esc(c.label)}</div>
                  <div class="mono muted" style="font-size:11.5px;">${esc(c.effective_host)}:${esc(c.effective_port)}</div>
                </div>
              </td>
              <td data-label="协议"><span class="pill ${svcColor}">${esc(c.svc_label)}</span></td>
              <td data-label="转发通路" data-mobile="full">${ribbon}</td>
              <td data-label="实时速率" class="num">
                <div style="color:var(--chart-rx);font-weight:600;">↓ ${fmtBps(ct.dn_bps)}</div>
                <div style="color:var(--chart-tx);font-size:11.5px;">↑ ${fmtBps(ct.up_bps)}</div>
              </td>
              <td data-label="累计流量" class="num">
                <div>↓ ${fmtBytes(ct.dn_bytes)}</div>
                <div class="muted" style="font-size:11.5px;">↑ ${fmtBytes(ct.up_bytes)}</div>
              </td>
              <td data-label="出口 / 客户端" data-mobile="full"><div>${cliHtml}</div></td>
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
            <td data-mobile="head"><div><strong>${esc(n.name)}</strong> <span class="muted mono" style="font-size:11.5px;">#${n.id}</span></div></td>
            <td data-label="状态">${stPill}</td>
            <td data-label="运行时间" class="num">${fmtUptime(nt.uptime)}</td>
            <td data-label="负载" class="num">${nt.status === "online" ? Number(nt.load || 0).toFixed(2) : "-"}</td>
            <td data-label="内存" class="num">
              ${nt.status === "online" ? `<span><span class="meter-bar"><span class="meter-fill ${memCls}" style="width:${memPct}%;"></span></span> <span style="margin-left:6px;">${memPct}%</span></span>` : "-"}
            </td>
            <td data-label="BBR / 队列"><div>${bbrHtml}</div></td>
            <td data-label="运行组件" data-mobile="full"><div>${comps}</div></td>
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
    const setX = (clientX) => {
      const rect = canvas.getBoundingClientRect();
      chartHoverX = clientX - rect.left;
      drawTrafficChart();
    };
    const clearX = () => {
      chartHoverX = null;
      const tip = $("#chart-tooltip");
      if (tip) tip.classList.remove("visible");
      drawTrafficChart();
    };
    canvas.addEventListener("mousemove", (e) => setX(e.clientX));
    canvas.addEventListener("mouseleave", clearX);
    canvas.addEventListener("touchstart", (e) => {
      if (e.touches.length === 1) setX(e.touches[0].clientX);
    }, { passive: true });
    canvas.addEventListener("touchmove", (e) => {
      if (e.touches.length === 1) setX(e.touches[0].clientX);
    }, { passive: true });
    canvas.addEventListener("touchend", clearX, { passive: true });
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
    const compact = W < 460;
    const padL = compact ? 60 : 64, padR = 14, padT = 14, padB = 26;
    const plotW = W - padL - padR;
    const plotH = H - padT - padB;

    const style = getComputedStyle(document.documentElement);
    const isDark = APP.theme === "dark";
    const chartPal = getPalette().chart[isDark ? "dark" : "light"];
    const colTx = style.getPropertyValue("--chart-tx").trim() || "#FF5CAE";
    const colRx = style.getPropertyValue("--chart-rx").trim() || "#00A3D9";
    const colGrid = style.getPropertyValue("--chart-grid").trim() || "rgba(11,61,145,0.09)";
    const colText = style.getPropertyValue("--text-tertiary").trim() || "#7186A6";

    let maxVal = 1_000_000; // minimum 1 Mbps scale
    for (const pt of series) {
      if (pt.dn_bps > maxVal) maxVal = pt.dn_bps;
      if (pt.up_bps > maxVal) maxVal = pt.up_bps;
    }
    // Nice rounded ceiling
    const mag = Math.pow(10, Math.floor(Math.log10(maxVal)));
    maxVal = Math.ceil((maxVal * 1.15) / mag) * mag;

    const peakEl = $("#chart-peak");
    const liveRxEl = $("#chart-live-rx");
    const liveTxEl = $("#chart-live-tx");
    const peakRxEl = $("#chart-peak-rx");
    const peakTxEl = $("#chart-peak-tx");
    if (series.length) {
      const lastPt = series[series.length - 1];
      const pDn = Math.max(...series.map((p) => p.dn_bps));
      const pUp = Math.max(...series.map((p) => p.up_bps));
      if (liveRxEl) liveRxEl.textContent = fmtBps(lastPt.dn_bps);
      if (liveTxEl) liveTxEl.textContent = fmtBps(lastPt.up_bps);
      if (peakRxEl) peakRxEl.textContent = `峰值 ${fmtBps(pDn)}`;
      if (peakTxEl) peakTxEl.textContent = `峰值 ${fmtBps(pUp)}`;
      if (peakEl) peakEl.textContent = compact ? `峰 ↓${fmtBps(pDn)}` : `合计峰值 ${fmtBps(Math.max(...series.map((p) => (p.dn_bps || 0) + (p.up_bps || 0))))}`;
    }

    // Enterprise dashed horizontal gridlines & solid baseline axis
    ctx.font = `500 10.5px ${style.getPropertyValue("--font-mono")}`;
    ctx.fillStyle = colText;
    ctx.textAlign = "right";
    ctx.textBaseline = "middle";
    const rows = 4;
    for (let i = 0; i <= rows; i++) {
      const y = padT + (plotH * i) / rows;
      const val = maxVal * (1 - i / rows);
      ctx.strokeStyle = colGrid;
      ctx.lineWidth = 1;
      if (i < rows) ctx.setLineDash([2, 3]);
      else ctx.setLineDash([]);
      ctx.beginPath();
      ctx.moveTo(padL, Math.round(y) + 0.5);
      ctx.lineTo(W - padR, Math.round(y) + 0.5);
      ctx.stroke();
      ctx.fillText(fmtBps(val), padL - 8, y);
    }
    ctx.setLineDash([]);

    if (series.length < 2) {
      ctx.textAlign = "center";
      ctx.fillText("等待采集实时流量采样…", padL + plotW / 2, padT + plotH / 2);
      return;
    }

    const xOf = (idx) => padL + (plotW * idx) / (series.length - 1);
    const yOf = (val) => padT + plotH * (1 - Math.min(1, val / maxVal));

    // X time ticks (edge-aligned so leftmost/rightmost timestamps never clip)
    ctx.textBaseline = "top";
    const ticks = Math.min(compact ? 3 : 5, series.length);
    for (let i = 0; i < ticks; i++) {
      const idx = Math.round(((series.length - 1) * i) / (ticks - 1));
      ctx.textAlign = i === 0 ? "left" : i === ticks - 1 ? "right" : "center";
      ctx.fillText(fmtTime(series[idx].ts), xOf(idx), H - padB + 8);
    }

    function drawSpline(key, color, alphaTop, alphaMid, strokeWidth) {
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

      // Clean vertical area wash
      trace();
      ctx.lineTo(pts[pts.length - 1][0], padT + plotH);
      ctx.lineTo(pts[0][0], padT + plotH);
      ctx.closePath();
      const grad = ctx.createLinearGradient(0, padT, 0, padT + plotH);
      grad.addColorStop(0, alphaTop);
      grad.addColorStop(0.65, alphaMid);
      grad.addColorStop(1, "rgba(0,0,0,0)");
      ctx.fillStyle = grad;
      ctx.fill();

      // Precision spline stroke
      trace();
      ctx.strokeStyle = color;
      ctx.lineWidth = strokeWidth;
      ctx.lineJoin = "round";
      ctx.lineCap = "round";
      ctx.stroke();

      // Crisp ringed live edge anchor
      const last = pts[pts.length - 1];
      ctx.fillStyle = chartPal.dotFill;
      ctx.strokeStyle = color;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.arc(last[0], last[1], 3.2, 0, Math.PI * 2);
      ctx.fill();
      ctx.stroke();
    }

    drawSpline("dn_bps", colRx, chartPal.rxTop, chartPal.rxMid, 2.0);
    drawSpline("up_bps", colTx, chartPal.txTop, chartPal.txMid, 1.75);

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
      ctx.setLineDash([2, 3]);
      ctx.beginPath();
      ctx.moveTo(cx, padT);
      ctx.lineTo(cx, padT + plotH);
      ctx.stroke();
      ctx.setLineDash([]);

      for (const [y, col] of [[yDn, colRx], [yUp, colTx]]) {
        ctx.fillStyle = chartPal.dotFill;
        ctx.strokeStyle = col;
        ctx.lineWidth = 2.2;
        ctx.beginPath();
        ctx.arc(cx, y, 4, 0, Math.PI * 2);
        ctx.fill();
        ctx.stroke();
      }

      if (tip) {
        tip.innerHTML = `
          <div class="mono muted" style="font-size:10.5px;margin-bottom:5px;">${fmtTime(pt.ts)}</div>
          <div class="chart-tip-row"><span style="display:inline-flex;align-items:center;gap:6px;"><i class="legend-dot" style="background:var(--chart-rx);margin:0;"></i>下行 RX</span><strong class="num" style="color:var(--chart-rx);">${fmtBps(pt.dn_bps)}</strong></div>
          <div class="chart-tip-row"><span style="display:inline-flex;align-items:center;gap:6px;"><i class="legend-dot" style="background:var(--chart-tx);margin:0;"></i>上行 TX</span><strong class="num" style="color:var(--chart-tx);">${fmtBps(pt.up_bps)}</strong></div>
          <div class="chart-tip-row total"><span>总吞吐</span><span class="num">${fmtBps((pt.dn_bps || 0) + (pt.up_bps || 0))}</span></div>
        `;
        const left = cx + 14 + 172 > W ? cx - 180 : cx + 14;
        tip.style.left = `${Math.max(8, left)}px`;
        tip.style.top = `${Math.max(10, Math.min(yDn, yUp) - 10)}px`;
        tip.classList.add("visible");
      }
    }
  }

  // ========================================================================
  //  VIEW 2: Interactive SVG Network Topology (Full-Canvas + Collapsible Inspector)
  // ========================================================================
  function setTopoInspector(open) {
    APP.topoInspectorOpen = !!open;
    const layout = $("#topo-layout");
    const insp = $("#topo-inspector");
    const bd = $("#topo-insp-backdrop");
    if (layout) layout.classList.toggle("inspector-open", APP.topoInspectorOpen);
    if (insp) {
      insp.classList.toggle("open", APP.topoInspectorOpen);
      insp.setAttribute("aria-hidden", APP.topoInspectorOpen ? "false" : "true");
    }
    if (bd) bd.classList.toggle("open", APP.topoInspectorOpen);
  }

  function updateTopoIpToggleBtn() {
    const btn = $("#topo-ip-toggle");
    if (!btn) return;
    const shown = !!APP.topoShowIps;
    btn.classList.toggle("active", shown);
    btn.setAttribute("aria-pressed", shown ? "true" : "false");
    btn.title = shown ? "当前已显示拓扑 IP，点击重新隐藏" : "当前已隐藏拓扑 IP，点击显示全部 IP";
    btn.innerHTML = shown
      ? `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg><span>隐藏 IP</span>`
      : `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94"/><path d="M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19"/><path d="M14.12 14.12a3 3 0 1 1-4.24-4.24"/><line x1="2" y1="2" x2="22" y2="22"/></svg><span>显示 IP</span>`;
  }

  function fmtTopoIp(val, emptyText = "", compact = false) {
    if (!val) return emptyText;
    if (APP.topoShowIps) return val;
    return compact ? "••.••.••.••" : "•••.•••.•••.•••";
  }

  function renderTopologyPage() {
    if (APP.topoAbort) {
      APP.topoAbort.abort();
      APP.topoAbort = null;
    }
    APP.topoAbort = new AbortController();
    const { signal } = APP.topoAbort;

    $("#view-root").innerHTML = `
      <div class="topo-layout${APP.topoInspectorOpen ? " inspector-open" : ""}" id="topo-layout">
        <div class="topo-stage" id="topo-stage">
          <svg id="topo-svg" class="topo-svg" xmlns="http://www.w3.org/2000/svg"></svg>

          <div class="topo-toolbar-left">
            <div class="topo-controls">
              <button class="btn btn-ghost btn-sm" id="topo-zoom-out" title="缩小">−</button>
              <span class="topo-zoom-pct num" id="topo-zoom-pct" title="点击自适应居中">100%</span>
              <button class="btn btn-ghost btn-sm" id="topo-zoom-in" title="放大">+</button>
              <button class="btn btn-ghost btn-sm" id="topo-fit" title="自适应全部节点">适应</button>
            </div>
            <button type="button" class="topo-ip-toggle" id="topo-ip-toggle" aria-pressed="false"></button>
          </div>

          <button type="button" class="topo-insp-toggle" id="topo-inspector-toggle" title="展开对象检查器">
            <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2"/><line x1="15" y1="4" x2="15" y2="20"/></svg>
            <span>对象检查器</span>
          </button>

          <div class="topo-legend">
            <span class="topo-legend-item"><i class="topo-line" style="background:var(--accent-violet);"></i>WG-TCP 伪装</span>
            <span class="topo-legend-item"><i class="topo-line" style="background:var(--accent-emerald);"></i>WireGuard</span>
            <span class="topo-legend-item"><i class="topo-line" style="background:var(--accent-amber);"></i>IX 内网直转</span>
            <span class="topo-legend-item"><i class="topo-line" style="background:var(--accent-cyan);"></i>iptables 直转</span>
            <span class="topo-legend-hint">点击节点或连线查看详情 · 滚轮缩放 / 拖拽平移</span>
          </div>
        </div>

        <div class="topo-insp-backdrop${APP.topoInspectorOpen ? " open" : ""}" id="topo-insp-backdrop"></div>
        <aside class="topo-inspector${APP.topoInspectorOpen ? " open" : ""}" id="topo-inspector" aria-hidden="${APP.topoInspectorOpen ? "false" : "true"}">
          <div class="sheet-grabber mobile-only"><span></span></div>
          <div class="card-head">
            <div>
              <h2 class="card-title">对象检查器</h2>
            </div>
            <button type="button" class="btn btn-ghost btn-sm" id="topo-inspector-close" title="收起检查器">
              <span>收起</span>
              <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/></svg>
            </button>
          </div>
          <div class="topo-inspector-body" id="topo-inspector-body"></div>
        </aside>
      </div>
    `;

    const stage = $("#topo-stage");
    let dragging = false, moved = false, sx = 0, sy = 0, ox = 0, oy = 0;
    let pinchDist = 0, pinchScale = 1, pinchOx = 0, pinchOy = 0, pinchMidX = 0, pinchMidY = 0;

    const zoomAround = (cx, cy, nextK) => {
      const clamped = Math.max(0.45, Math.min(2.6, nextK));
      const ratio = clamped / (APP.topoTransform.k || 1);
      APP.topoTransform.x = cx - (cx - APP.topoTransform.x) * ratio;
      APP.topoTransform.y = cy - (cy - APP.topoTransform.y) * ratio;
      APP.topoTransform.k = clamped;
      APP.topoUserAdjusted = true;
      applyTopoTransform();
    };

    stage.addEventListener("wheel", (e) => {
      e.preventDefault();
      const r = stage.getBoundingClientRect();
      const factor = e.deltaY < 0 ? 1.12 : 0.89;
      zoomAround(e.clientX - r.left, e.clientY - r.top, APP.topoTransform.k * factor);
    }, { passive: false, signal });

    stage.addEventListener("mousedown", (e) => {
      if (e.target.closest("[data-topo-click]") || e.target.closest(".topo-toolbar-left") || e.target.closest(".topo-controls") || e.target.closest(".topo-insp-toggle") || e.target.closest(".topo-legend")) return;
      dragging = true;
      moved = false;
      sx = e.clientX; sy = e.clientY;
      ox = APP.topoTransform.x; oy = APP.topoTransform.y;
    }, { signal });
    window.addEventListener("mousemove", (e) => {
      if (!dragging) return;
      const dx = e.clientX - sx, dy = e.clientY - sy;
      if (Math.hypot(dx, dy) > 4) moved = true;
      APP.topoTransform.x = ox + dx;
      APP.topoTransform.y = oy + dy;
      APP.topoUserAdjusted = true;
      applyTopoTransform();
    }, { signal });
    window.addEventListener("mouseup", () => {
      if (dragging && !moved && APP.topoInspectorOpen) setTopoInspector(false);
      dragging = false;
    }, { signal });

    // iOS / Touch 1-finger pan + 2-finger pinch-to-zoom around pinch midpoint
    const touchDist = (t1, t2) => Math.hypot(t2.clientX - t1.clientX, t2.clientY - t1.clientY);
    stage.addEventListener("touchstart", (e) => {
      if (e.target.closest(".topo-toolbar-left") || e.target.closest(".topo-controls") || e.target.closest(".topo-insp-toggle") || e.target.closest(".topo-legend")) return;
      if (e.touches.length === 1 && !e.target.closest("[data-topo-click]")) {
        dragging = true;
        moved = false;
        sx = e.touches[0].clientX; sy = e.touches[0].clientY;
        ox = APP.topoTransform.x; oy = APP.topoTransform.y;
      } else if (e.touches.length === 2) {
        dragging = false;
        const r = stage.getBoundingClientRect();
        pinchDist = touchDist(e.touches[0], e.touches[1]);
        pinchScale = APP.topoTransform.k;
        pinchOx = APP.topoTransform.x;
        pinchOy = APP.topoTransform.y;
        pinchMidX = (e.touches[0].clientX + e.touches[1].clientX) / 2 - r.left;
        pinchMidY = (e.touches[0].clientY + e.touches[1].clientY) / 2 - r.top;
      }
    }, { passive: true, signal });
    stage.addEventListener("touchmove", (e) => {
      if (e.touches.length === 1 && dragging) {
        e.preventDefault();
        const dx = e.touches[0].clientX - sx, dy = e.touches[0].clientY - sy;
        if (Math.hypot(dx, dy) > 4) moved = true;
        APP.topoTransform.x = ox + dx;
        APP.topoTransform.y = oy + dy;
        APP.topoUserAdjusted = true;
        applyTopoTransform();
      } else if (e.touches.length === 2 && pinchDist > 0) {
        e.preventDefault();
        const r = stage.getBoundingClientRect();
        const curMidX = (e.touches[0].clientX + e.touches[1].clientX) / 2 - r.left;
        const curMidY = (e.touches[0].clientY + e.touches[1].clientY) / 2 - r.top;
        const nextK = Math.max(0.45, Math.min(2.6, pinchScale * (touchDist(e.touches[0], e.touches[1]) / pinchDist)));
        const ratio = nextK / (pinchScale || 1);
        APP.topoTransform.x = curMidX - (pinchMidX - pinchOx) * ratio;
        APP.topoTransform.y = curMidY - (pinchMidY - pinchOy) * ratio;
        APP.topoTransform.k = nextK;
        APP.topoUserAdjusted = true;
        applyTopoTransform();
      }
    }, { passive: false, signal });
    stage.addEventListener("touchend", () => {
      if (dragging && !moved && APP.topoInspectorOpen) setTopoInspector(false);
      dragging = false;
      pinchDist = 0;
    }, { passive: true, signal });

    $("#topo-zoom-in").addEventListener("click", () => {
      zoomAround(stage.clientWidth / 2, stage.clientHeight / 2, APP.topoTransform.k * 1.18);
    }, { signal });
    $("#topo-zoom-out").addEventListener("click", () => {
      zoomAround(stage.clientWidth / 2, stage.clientHeight / 2, APP.topoTransform.k / 1.18);
    }, { signal });
    const doFit = () => {
      APP.topoUserAdjusted = false;
      fitTopology();
    };
    $("#topo-fit").addEventListener("click", doFit, { signal });
    $("#topo-zoom-pct").addEventListener("click", doFit, { signal });
    updateTopoIpToggleBtn();
    $("#topo-ip-toggle").addEventListener("click", (ev) => {
      ev.stopPropagation();
      APP.topoShowIps = !APP.topoShowIps;
      updateTopoIpToggleBtn();
      renderTopology();
    }, { signal });
    $("#topo-inspector-toggle").addEventListener("click", () => {
      if (!APP.topoSelected && APP.state?.nodes?.length) {
        APP.topoSelected = { kind: "node", id: APP.state.nodes[0].name };
        renderTopology();
      }
      setTopoInspector(true);
    }, { signal });
    $("#topo-inspector-close").addEventListener("click", () => setTopoInspector(false), { signal });
    $("#topo-insp-backdrop").addEventListener("click", () => setTopoInspector(false), { signal });

    renderTopology();
  }

  function applyTopoTransform() {
    const vp = $("#topo-viewport");
    if (vp) vp.setAttribute("transform", `translate(${APP.topoTransform.x.toFixed(1)}, ${APP.topoTransform.y.toFixed(1)}) scale(${APP.topoTransform.k.toFixed(4)})`);
    const pct = $("#topo-zoom-pct");
    if (pct) pct.textContent = `${Math.round((APP.topoTransform.k || 1) * 100)}%`;
  }

  function fitTopology() {
    const stage = $("#topo-stage");
    const b = APP.topoBounds;
    if (!stage || !b) return;
    const stageW = Math.max(300, stage.clientWidth);
    const stageH = Math.max(340, stage.clientHeight);
    const isPortrait = stageW < 640;
    const padX = isPortrait ? 16 : 34;
    const padTop = isPortrait ? 58 : 64;
    const padBot = isPortrait ? 56 : 60;
    const availW = Math.max(160, stageW - padX * 2);
    const availH = Math.max(180, stageH - padTop - padBot);
    const contentW = Math.max(120, b.maxX - b.minX);
    const contentH = Math.max(120, b.maxY - b.minY);
    const rawK = Math.min(availW / contentW, availH / contentH);
    // Keep typography crisp & readable on both Desktop and iOS portrait
    const k = isPortrait
      ? Math.max(0.76, Math.min(1.08, rawK))
      : Math.max(0.72, Math.min(1.25, rawK));
    const cx = (b.minX + b.maxX) / 2;
    const cy = (b.minY + b.maxY) / 2;
    const targetCx = stageW / 2;
    const targetCy = padTop + availH / 2;
    const fitY = contentH * k > availH ? (padTop - b.minY * k) : (targetCy - cy * k);
    APP.topoTransform = { x: targetCx - cx * k, y: fitY, k };
    applyTopoTransform();
  }

  function renderTopology() {
    const svg = $("#topo-svg");
    const stage = $("#topo-stage");
    if (!svg || !stage || !APP.state) return;
    const st = APP.state;
    const latest = APP.telemetry?.latest || {};

    const stageW = Math.max(300, stage.clientWidth || 960);
    const stageH = Math.max(340, stage.clientHeight || 560);
    const vertical = stageW < 640;

    // 1. Collect active graph edges & separate active vs idle/standby nodes
    const edgeMap = new Map();
    const activeSet = new Set();
    const entrySet = new Set();
    const exitSet = new Set();
    const outAdj = new Map();
    const inAdj = new Map();
    const dirPairs = [];
    const seenDir = new Set();

    for (const c of st.chains) {
      if (c.error || !c.nodes.length) continue;
      const ct = latest.chains?.[c.name] || {};
      c.nodes.forEach((nn) => activeSet.add(nn));
      entrySet.add(c.nodes[0]);
      exitSet.add(c.nodes[c.nodes.length - 1]);

      const eKey = `__client__->${c.nodes[0]}`;
      if (!edgeMap.has(eKey)) edgeMap.set(eKey, { from: "__client__", to: c.nodes[0], type: "client", chains: [], rtt: -1 });
      edgeMap.get(eKey).chains.push(c);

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
        const dp = `${a}|${b}`;
        if (a !== b && !seenDir.has(dp)) {
          seenDir.add(dp);
          dirPairs.push([a, b]);
          if (!outAdj.has(a)) outAdj.set(a, []);
          if (!inAdj.has(b)) inAdj.set(b, []);
          outAdj.get(a).push(b);
          inAdj.get(b).push(a);
        }
      }
    }

    const activeNodes = st.nodes.filter((n) => activeSet.has(n.name));
    const idleNodes = st.nodes.filter((n) => !activeSet.has(n.name));

    // 2. Topological longest-path rank assignment (eliminates ugly intra-column vertical hops)
    const rank = {};
    for (const n of activeNodes) rank[n.name] = 0;
    for (let iter = 0; iter < activeNodes.length; iter++) {
      let changed = false;
      for (const [a, b] of dirPairs) {
        if ((rank[b] ?? 0) < (rank[a] ?? 0) + 1) {
          rank[b] = (rank[a] ?? 0) + 1;
          changed = true;
        }
      }
      if (!changed) break;
    }
    let maxRank = 0;
    for (const n of activeNodes) maxRank = Math.max(maxRank, rank[n.name] || 0);
    // Align pure exit nodes (no outgoing hops to other VPS) neatly to the rightmost tier
    for (const n of activeNodes) {
      if (exitSet.has(n.name) && !(outAdj.get(n.name)?.length)) {
        rank[n.name] = maxRank;
      }
    }

    const tiers = [];
    for (let r = 0; r <= maxRank; r++) tiers.push([]);
    for (const n of activeNodes) tiers[rank[n.name] || 0].push(n);
    const nonEmptyTiers = tiers.filter((a) => a.length > 0);

    // 3. Sugiyama barycenter sweeps (6 alternating passes to minimize edge crossings)
    const rowIdx = {};
    const refreshRowIdx = () => {
      nonEmptyTiers.forEach((arr) => arr.forEach((n, i) => { rowIdx[n.name] = i; }));
    };
    refreshRowIdx();
    for (let sweep = 0; sweep < 6; sweep++) {
      const forward = sweep % 2 === 0;
      const start = forward ? 1 : nonEmptyTiers.length - 2;
      const end = forward ? nonEmptyTiers.length : -1;
      const step = forward ? 1 : -1;
      for (let ti = start; ti !== end; ti += step) {
        const arr = nonEmptyTiers[ti];
        const scored = arr.map((n, curI) => {
          const nbrs = forward ? (inAdj.get(n.name) || []) : (outAdj.get(n.name) || []);
          const vals = nbrs.map((nb) => rowIdx[nb]).filter((v) => v !== undefined);
          const avg = vals.length ? vals.reduce((s, v) => s + v, 0) / vals.length : curI;
          return { n, score: avg + curI * 0.001 };
        });
        scored.sort((a, b) => a.score - b.score);
        nonEmptyTiers[ti] = scored.map((x) => x.n);
        refreshRowIdx();
      }
    }

    // 4. Compute clean symmetric grid coordinates + neat standby shelf for unused nodes
    const NW = vertical ? 166 : 196;
    const NH = vertical ? 86 : 92;
    const ER = vertical ? 30 : 34;

    const pos = {};
    const tierOf = { __client__: -1, __internet__: nonEmptyTiers.length };
    const tierBoxes = [];
    let standbyDivider = null;
    let activeGraphMaxY = 60;

    if (!vertical) {
      const maxInTier = Math.max(1, ...nonEmptyTiers.map((a) => a.length));
      const tierStepX = nonEmptyTiers.length >= 3 ? 326 : 350;
      const nodeStepY = maxInTier >= 4 ? 132 : maxInTier === 3 ? 148 : 168;
      const totalSpanX = Math.max(0, (nonEmptyTiers.length - 1) * tierStepX);
      const startX = -totalSpanX / 2;

      nonEmptyTiers.forEach((arr, ti) => {
        const tx = startX + ti * tierStepX;
        const startY = -((arr.length - 1) * nodeStepY) / 2;
        let tMinY = Infinity, tMaxY = -Infinity;
        arr.forEach((n, i) => {
          const ny = startY + i * nodeStepY;
          pos[n.name] = { x: tx, y: ny };
          tierOf[n.name] = ti;
          tMinY = Math.min(tMinY, ny - NH / 2);
          tMaxY = Math.max(tMaxY, ny + NH / 2);
        });
        tierBoxes[ti] = { x: tx, minY: tMinY, maxY: tMaxY };
        activeGraphMaxY = Math.max(activeGraphMaxY, tMaxY);
      });

      if (nonEmptyTiers.length > 0) {
        pos.__client__ = { x: startX - NW / 2 - 110, y: 0 };
        pos.__internet__ = { x: startX + totalSpanX + NW / 2 + 110, y: 0 };
      } else {
        pos.__client__ = { x: -240, y: 0 };
        pos.__internet__ = { x: 240, y: 0 };
      }
    } else {
      // Portrait iOS / mobile vertical top-to-bottom layout
      const tierStepY = 178;
      const nodeStepX = 188;
      const totalSpanY = Math.max(0, (nonEmptyTiers.length - 1) * tierStepY);
      const startY = -totalSpanY / 2;

      nonEmptyTiers.forEach((arr, ti) => {
        const ty = startY + ti * tierStepY;
        const startX = -((arr.length - 1) * nodeStepX) / 2;
        let tMinX = Infinity, tMaxX = -Infinity;
        arr.forEach((n, i) => {
          const nx = startX + i * nodeStepX;
          pos[n.name] = { x: nx, y: ty };
          tierOf[n.name] = ti;
          tMinX = Math.min(tMinX, nx - NW / 2);
          tMaxX = Math.max(tMaxX, nx + NW / 2);
        });
        tierBoxes[ti] = { y: ty, minX: tMinX, maxX: tMaxX };
        activeGraphMaxY = Math.max(activeGraphMaxY, ty + NH / 2);
      });

      if (nonEmptyTiers.length > 0) {
        pos.__client__ = { x: 0, y: startY - NH / 2 - 84 };
        pos.__internet__ = { x: 0, y: startY + totalSpanY + NH / 2 + 84 };
        activeGraphMaxY = Math.max(activeGraphMaxY, pos.__internet__.y + ER);
      } else {
        pos.__client__ = { x: 0, y: -120 };
        pos.__internet__ = { x: 0, y: 120 };
        activeGraphMaxY = 150;
      }
    }

    const style = getComputedStyle(document.documentElement);
    const isDark = APP.theme === "dark";
    const topoPal = getPalette().topo[isDark ? "dark" : "light"];
    const outerStroke = topoPal.outerStroke;
    const selectStroke = topoPal.selectStroke;
    const txtPri = style.getPropertyValue("--text-primary").trim();
    const txtTer = style.getPropertyValue("--text-tertiary").trim();
    const accentPri = style.getPropertyValue("--accent-primary").trim() || topoPal.online;

    const defsSvg = `
      <defs>
        <linearGradient id="topo-node-glass" x1="0" y1="0" x2="0.6" y2="1">
          <stop offset="0%" stop-color="${topoPal.nodeTop}" stop-opacity="${topoPal.nodeTopOp}"/>
          <stop offset="100%" stop-color="${topoPal.nodeBot}" stop-opacity="${topoPal.nodeBotOp}"/>
        </linearGradient>
        <linearGradient id="topo-pill-glass" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stop-color="${topoPal.pillTop}" stop-opacity="0.98"/>
          <stop offset="100%" stop-color="${topoPal.pillBot}" stop-opacity="0.96"/>
        </linearGradient>
        <filter id="topo-shadow" x="-14%" y="-14%" width="128%" height="136%">
          <feDropShadow dx="0" dy="3" stdDeviation="4.5" flood-color="${topoPal.shadow}" flood-opacity="${topoPal.shadowOp}"/>
        </filter>
      </defs>
    `;

    // Build obstacle boxes & content bounds
    const nodeBoxes = [];
    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
    const expandBounds = (x1, y1, x2, y2) => {
      minX = Math.min(minX, x1); minY = Math.min(minY, y1);
      maxX = Math.max(maxX, x2); maxY = Math.max(maxY, y2);
    };
    if (nonEmptyTiers.length > 0) {
      for (const ep of [pos.__client__, pos.__internet__]) {
        nodeBoxes.push({ x1: ep.x - ER - 8, y1: ep.y - ER - 8, x2: ep.x + ER + 8, y2: ep.y + ER + 8 });
        expandBounds(ep.x - ER, ep.y - ER, ep.x + ER, ep.y + ER);
      }
    }
    for (const n of st.nodes) {
      const p = pos[n.name];
      if (!p) continue;
      nodeBoxes.push({ x1: p.x - NW / 2 - 12, y1: p.y - NH / 2 - 12, x2: p.x + NW / 2 + 12, y2: p.y + NH / 2 + 12 });
      expandBounds(p.x - NW / 2, p.y - NH / 2, p.x + NW / 2, p.y + NH / 2);
    }

    // 5. Assign sorted staggered port offsets so lines never mash at a single vertex
    const edgeEntries = Array.from(edgeMap.entries());
    const outPorts = new Map();
    const inPorts = new Map();
    for (const [ekey, e] of edgeEntries) {
      if (!pos[e.from] || !pos[e.to]) continue;
      if (!outPorts.has(e.from)) outPorts.set(e.from, []);
      if (!inPorts.has(e.to)) inPorts.set(e.to, []);
      outPorts.get(e.from).push({ ekey, e });
      inPorts.get(e.to).push({ ekey, e });
    }
    const portOffsetOut = {};
    const portOffsetIn = {};
    for (const [nodeId, list] of outPorts.entries()) {
      list.sort((a, b) => (vertical ? pos[a.e.to].x - pos[b.e.to].x : pos[a.e.to].y - pos[b.e.to].y));
      const maxSpread = nodeId === "__client__" ? 12 : (vertical ? 34 : 24);
      const step = list.length > 1 ? Math.min(15, (maxSpread * 2) / (list.length - 1)) : 0;
      list.forEach((item, i) => { portOffsetOut[item.ekey] = (i - (list.length - 1) / 2) * step; });
    }
    for (const [nodeId, list] of inPorts.entries()) {
      list.sort((a, b) => (vertical ? pos[a.e.from].x - pos[b.e.from].x : pos[a.e.from].y - pos[b.e.from].y));
      const maxSpread = nodeId === "__internet__" ? 12 : (vertical ? 34 : 24);
      const step = list.length > 1 ? Math.min(15, (maxSpread * 2) / (list.length - 1)) : 0;
      list.forEach((item, i) => { portOffsetIn[item.ekey] = (i - (list.length - 1) / 2) * step; });
    }

    // Helper: clean rounded-corner bus path for skip-tier edges
    const buildRoundedBusH = (x1, y1, x2, y2, laneY, turnX1, turnX2) => {
      const s1 = laneY < y1 ? -1 : 1;
      const s2 = y2 > laneY ? 1 : -1;
      const r = Math.max(0, Math.min(18, Math.abs(laneY - y1) / 2, Math.abs(y2 - laneY) / 2, Math.abs(turnX2 - turnX1) / 4));
      return (
        `M ${x1.toFixed(1)} ${y1.toFixed(1)} ` +
        `L ${(turnX1 - r).toFixed(1)} ${y1.toFixed(1)} ` +
        `Q ${turnX1.toFixed(1)} ${y1.toFixed(1)}, ${turnX1.toFixed(1)} ${(y1 + s1 * r).toFixed(1)} ` +
        `L ${turnX1.toFixed(1)} ${(laneY - s1 * r).toFixed(1)} ` +
        `Q ${turnX1.toFixed(1)} ${laneY.toFixed(1)}, ${(turnX1 + r).toFixed(1)} ${laneY.toFixed(1)} ` +
        `L ${(turnX2 - r).toFixed(1)} ${laneY.toFixed(1)} ` +
        `Q ${turnX2.toFixed(1)} ${laneY.toFixed(1)}, ${turnX2.toFixed(1)} ${(laneY + s2 * r).toFixed(1)} ` +
        `L ${turnX2.toFixed(1)} ${(y2 - s2 * r).toFixed(1)} ` +
        `Q ${turnX2.toFixed(1)} ${y2.toFixed(1)}, ${(turnX2 + r).toFixed(1)} ${y2.toFixed(1)} ` +
        `L ${x2.toFixed(1)} ${y2.toFixed(1)}`
      );
    };
    const buildRoundedBusV = (x1, y1, x2, y2, laneX, turnY1, turnY2) => {
      const s1 = laneX < x1 ? -1 : 1;
      const s2 = x2 > laneX ? 1 : -1;
      const r = Math.max(0, Math.min(16, Math.abs(laneX - x1) / 2, Math.abs(x2 - laneX) / 2, Math.abs(turnY2 - turnY1) / 4));
      return (
        `M ${x1.toFixed(1)} ${y1.toFixed(1)} ` +
        `L ${x1.toFixed(1)} ${(turnY1 - r).toFixed(1)} ` +
        `Q ${x1.toFixed(1)} ${turnY1.toFixed(1)}, ${(x1 + s1 * r).toFixed(1)} ${turnY1.toFixed(1)} ` +
        `L ${(laneX - s1 * r).toFixed(1)} ${turnY1.toFixed(1)} ` +
        `Q ${laneX.toFixed(1)} ${turnY1.toFixed(1)}, ${laneX.toFixed(1)} ${(turnY1 + r).toFixed(1)} ` +
        `L ${laneX.toFixed(1)} ${(turnY2 - r).toFixed(1)} ` +
        `Q ${laneX.toFixed(1)} ${turnY2.toFixed(1)}, ${(laneX + s2 * r).toFixed(1)} ${turnY2.toFixed(1)} ` +
        `L ${(x2 - s2 * r).toFixed(1)} ${turnY2.toFixed(1)} ` +
        `Q ${x2.toFixed(1)} ${turnY2.toFixed(1)}, ${x2.toFixed(1)} ${(turnY2 + r).toFixed(1)} ` +
        `L ${x2.toFixed(1)} ${y2.toFixed(1)}`
      );
    };

    const placedPills = [];
    const overlaps = (a, b) => !(a.x2 < b.x1 || a.x1 > b.x2 || a.y2 < b.y1 || a.y1 > b.y2);
    const pillFits = (cx, cy, bw) => {
      const box = { x1: cx - bw / 2 - 4, y1: cy - 13, x2: cx + bw / 2 + 4, y2: cy + 13 };
      for (const nb of nodeBoxes) if (overlaps(box, nb)) return false;
      for (const pb of placedPills) if (overlaps(box, pb)) return false;
      return true;
    };

    let edgesSvg = "";
    let pillsSvg = "";
    const pairCount = {};
    for (const [, e] of edgeEntries) {
      const pk = `${e.from}|${e.to}`;
      pairCount[pk] = (pairCount[pk] || 0) + 1;
    }
    const pairIdx = {};
    let topBusCount = 0, botBusCount = 0;
    let leftBusCount = 0, rightBusCount = 0;

    for (const [ekey, e] of edgeEntries) {
      const p1 = pos[e.from], p2 = pos[e.to];
      if (!p1 || !p2) continue;
      const pk = `${e.from}|${e.to}`;
      const idx = pairIdx[pk] || 0;
      pairIdx[pk] = idx + 1;
      const total = pairCount[pk];
      const multiOffset = total > 1 ? (idx - (total - 1) / 2) * 34 : 0;

      const t1 = tierOf[e.from] ?? 0, t2 = tierOf[e.to] ?? 0;
      const tierSpan = Math.abs(t2 - t1);
      const isEp = e.type === "client" || e.type === "internet";
      const sameAxis = !vertical ? Math.abs(p1.y - p2.y) < 1 : Math.abs(p1.x - p2.x) < 1;

      let pathD = "";
      let evalPt;

      if (!vertical) {
        const dir = p2.x >= p1.x ? 1 : -1;
        const x1 = p1.x + (e.from === "__client__" ? ER : (NW / 2) * dir);
        const x2 = p2.x - (e.to === "__internet__" ? ER : (NW / 2) * dir);
        // Snap laser-straight when two adjacent nodes share the exact row and have 1 edge
        const useSnap = sameAxis && tierSpan === 1 && total === 1;
        const y1 = p1.y + (useSnap ? 0 : (portOffsetOut[ekey] || 0));
        const y2 = p2.y + (useSnap ? 0 : (portOffsetIn[ekey] || 0));

        if (tierSpan >= 2 && dir > 0) {
          // Architectural horizontal bus rail cleanly above or below intervening tiers
          const lo = Math.max(0, Math.min(t1, t2) + 1);
          const hi = Math.min(nonEmptyTiers.length - 1, Math.max(t1, t2) - 1);
          let midMinY = Infinity, midMaxY = -Infinity;
          for (let ti = lo; ti <= hi; ti++) {
            if (tierBoxes[ti]) {
              midMinY = Math.min(midMinY, tierBoxes[ti].minY);
              midMaxY = Math.max(midMaxY, tierBoxes[ti].maxY);
            }
          }
          if (!isFinite(midMinY)) { midMinY = Math.min(y1, y2) - NH / 2; midMaxY = Math.max(y1, y2) + NH / 2; }
          const goTop = isEp ? ((y1 + y2) / 2 < 0) : ((y1 + y2) / 2 <= 0);
          const laneIdx = goTop ? topBusCount++ : botBusCount++;
          const laneY = goTop
            ? Math.min(p1.y - NH / 2, p2.y - NH / 2, midMinY) - 44 - laneIdx * 36
            : Math.max(p1.y + NH / 2, p2.y + NH / 2, midMaxY) + 44 + laneIdx * 36;
          const turnX1 = x1 + 28 + laneIdx * 10;
          const turnX2 = x2 - 28 - laneIdx * 10;
          pathD = buildRoundedBusH(x1, y1, x2, y2, laneY, turnX1, turnX2);
          evalPt = (t) => ({ x: turnX1 + 20 + (turnX2 - turnX1 - 40) * t, y: laneY });
          expandBounds(Math.min(x1, x2), laneY - 18, Math.max(x1, x2), laneY + 18);
          activeGraphMaxY = Math.max(activeGraphMaxY, laneY + 18);
        } else if (multiOffset !== 0) {
          const mx = (x1 + x2) / 2;
          const my = (y1 + y2) / 2 + multiOffset;
          pathD = `M ${x1.toFixed(1)} ${y1.toFixed(1)} Q ${mx.toFixed(1)} ${my.toFixed(1)} ${x2.toFixed(1)} ${y2.toFixed(1)}`;
          evalPt = (t) => ({
            x: (1 - t) * (1 - t) * x1 + 2 * (1 - t) * t * mx + t * t * x2,
            y: (1 - t) * (1 - t) * y1 + 2 * (1 - t) * t * my + t * t * y2,
          });
        } else if (Math.abs(y1 - y2) < 1.5) {
          pathD = `M ${x1.toFixed(1)} ${y1.toFixed(1)} L ${x2.toFixed(1)} ${y2.toFixed(1)}`;
          evalPt = (t) => ({ x: x1 + (x2 - x1) * t, y: y1 + (y2 - y1) * t });
        } else {
          const dx = Math.abs(x2 - x1) * 0.48;
          const c1x = x1 + dx * dir, c2x = x2 - dx * dir;
          pathD = `M ${x1.toFixed(1)} ${y1.toFixed(1)} C ${c1x.toFixed(1)} ${y1.toFixed(1)}, ${c2x.toFixed(1)} ${y2.toFixed(1)}, ${x2.toFixed(1)} ${y2.toFixed(1)}`;
          evalPt = (t) => {
            const u = 1 - t;
            return {
              x: u * u * u * x1 + 3 * u * u * t * c1x + 3 * u * t * t * c2x + t * t * t * x2,
              y: u * u * u * y1 + 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t * y2,
            };
          };
        }
      } else {
        // Portrait vertical layout: top-to-bottom straight / cubic / rounded bus rails
        const dir = p2.y >= p1.y ? 1 : -1;
        const y1 = p1.y + (e.from === "__client__" ? ER : (NH / 2) * dir);
        const y2 = p2.y - (e.to === "__internet__" ? ER : (NH / 2) * dir);
        const useSnap = sameAxis && tierSpan === 1 && total === 1;
        const x1 = p1.x + (useSnap ? 0 : (portOffsetOut[ekey] || 0));
        const x2 = p2.x + (useSnap ? 0 : (portOffsetIn[ekey] || 0));

        if (tierSpan >= 2 && dir > 0) {
          const lo = Math.max(0, Math.min(t1, t2) + 1);
          const hi = Math.min(nonEmptyTiers.length - 1, Math.max(t1, t2) - 1);
          let midMinX = Infinity, midMaxX = -Infinity;
          for (let ti = lo; ti <= hi; ti++) {
            if (tierBoxes[ti]) {
              midMinX = Math.min(midMinX, tierBoxes[ti].minX);
              midMaxX = Math.max(midMaxX, tierBoxes[ti].maxX);
            }
          }
          if (!isFinite(midMinX)) { midMinX = Math.min(x1, x2) - NW / 2; midMaxX = Math.max(x1, x2) + NW / 2; }
          const goLeft = (x1 + x2) / 2 <= 0;
          const laneIdx = goLeft ? leftBusCount++ : rightBusCount++;
          const laneX = goLeft
            ? Math.min(p1.x - NW / 2, p2.x - NW / 2, midMinX) - 44 - laneIdx * 34
            : Math.max(p1.x + NW / 2, p2.x + NW / 2, midMaxX) + 44 + laneIdx * 34;
          const turnY1 = y1 + 24 + laneIdx * 8;
          const turnY2 = y2 - 24 - laneIdx * 8;
          pathD = buildRoundedBusV(x1, y1, x2, y2, laneX, turnY1, turnY2);
          evalPt = (t) => ({ x: laneX, y: turnY1 + 18 + (turnY2 - turnY1 - 36) * t });
          expandBounds(laneX - 48, Math.min(y1, y2), laneX + 48, Math.max(y1, y2));
        } else if (multiOffset !== 0) {
          const mx = (x1 + x2) / 2 + multiOffset;
          const my = (y1 + y2) / 2;
          pathD = `M ${x1.toFixed(1)} ${y1.toFixed(1)} Q ${mx.toFixed(1)} ${my.toFixed(1)} ${x2.toFixed(1)} ${y2.toFixed(1)}`;
          evalPt = (t) => ({
            x: (1 - t) * (1 - t) * x1 + 2 * (1 - t) * t * mx + t * t * x2,
            y: (1 - t) * (1 - t) * y1 + 2 * (1 - t) * t * my + t * t * y2,
          });
        } else if (Math.abs(x1 - x2) < 1.5) {
          pathD = `M ${x1.toFixed(1)} ${y1.toFixed(1)} L ${x2.toFixed(1)} ${y2.toFixed(1)}`;
          evalPt = (t) => ({ x: x1 + (x2 - x1) * t, y: y1 + (y2 - y1) * t });
        } else {
          const dy = Math.abs(y2 - y1) * 0.48;
          const c1y = y1 + dy * dir, c2y = y2 - dy * dir;
          pathD = `M ${x1.toFixed(1)} ${y1.toFixed(1)} C ${x1.toFixed(1)} ${c1y.toFixed(1)}, ${x2.toFixed(1)} ${c2y.toFixed(1)}, ${x2.toFixed(1)} ${y2.toFixed(1)}`;
          evalPt = (t) => {
            const u = 1 - t;
            return {
              x: u * u * u * x1 + 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t * x2,
              y: u * u * u * y1 + 3 * u * u * t * c1y + 3 * u * t * t * c2y + t * t * t * y2,
            };
          };
        }
      }

      const neutralEdge = topoPal.neutralEdge;
      const col = isEp ? neutralEdge : hopColor(e.type, isDark);
      const isSelected = APP.topoSelected?.kind === "edge" && APP.topoSelected.id === ekey;
      const sw = isSelected ? 2.8 : (e.type === "wg-tcp" ? 2.0 : 1.75);
      const isDash = e.type === "direct-lan" || e.type === "direct";

      edgesSvg += `
        <g data-topo-click="edge" data-topo-id="${esc(ekey)}" style="cursor:pointer;">
          <path d="${pathD}" fill="none" stroke="transparent" stroke-width="20"/>
          <path d="${pathD}" fill="none" stroke="${col}" stroke-width="${sw}" stroke-opacity="${isEp ? 0.50 : 0.24}"/>
          <path d="${pathD}" fill="none" stroke="${col}" stroke-width="${sw}" class="${isEp ? "" : "topo-edge-flow"}" ${isDash ? 'stroke-dasharray="4 5"' : ""}/>
        </g>
      `;

      if (!isEp) {
        const lbl = `${e.type === "wg-tcp" ? "WG·TCP" : e.type === "wg" ? "WG" : e.type === "direct-lan" ? "IX" : "直转"}${e.rtt >= 0 ? ` · ${e.rtt}ms` : ""}`;
        const bw = Math.max(66, lbl.length * 7.6 + 20);
        let chosen = evalPt(0.5);
        const candidates = [0.5, 0.38, 0.62, 0.30, 0.70, 0.24, 0.76];
        let found = false;
        for (const t of candidates) {
          const pt = evalPt(t);
          if (pillFits(pt.x, pt.y, bw)) { chosen = pt; found = true; break; }
        }
        if (!found) {
          for (const dy of [-26, 26, -46, 46]) {
            if (pillFits(chosen.x, chosen.y + dy, bw)) { chosen = { x: chosen.x, y: chosen.y + dy }; break; }
          }
        }
        placedPills.push({ x1: chosen.x - bw / 2 - 4, y1: chosen.y - 13, x2: chosen.x + bw / 2 + 4, y2: chosen.y + 13 });
        expandBounds(chosen.x - bw / 2, chosen.y - 13, chosen.x + bw / 2, chosen.y + 13);
        if (!vertical) activeGraphMaxY = Math.max(activeGraphMaxY, chosen.y + 16);

        pillsSvg += `
          <g data-topo-click="edge" data-topo-id="${esc(ekey)}" style="cursor:pointer;" filter="url(#topo-shadow)">
            <rect x="${(chosen.x - bw / 2).toFixed(1)}" y="${(chosen.y - 12).toFixed(1)}" width="${bw}" height="24" rx="12" fill="url(#topo-pill-glass)" stroke="${isSelected ? selectStroke : col}" stroke-width="${isSelected ? 1.8 : 1.15}"/>
            <text x="${chosen.x.toFixed(1)}" y="${(chosen.y + 4.2).toFixed(1)}" text-anchor="middle" font-size="11.5" font-weight="620" fill="${col}" font-family="ui-monospace,monospace">${esc(lbl)}</text>
          </g>
        `;
      }
    }

    // Place idle/standby nodes strictly below the active graph & bottom bus rails
    if (idleNodes.length > 0) {
      const stepX = vertical ? 188 : (NW + 28);
      const sbY = nonEmptyTiers.length > 0 ? activeGraphMaxY + (vertical ? 92 : 100) : 0;
      const sbStartX = -((idleNodes.length - 1) * stepX) / 2;
      idleNodes.forEach((n, i) => {
        const nx = sbStartX + i * stepX;
        pos[n.name] = { x: nx, y: sbY };
        tierOf[n.name] = -99;
        expandBounds(nx - NW / 2, sbY - NH / 2, nx + NW / 2, sbY + NH / 2);
      });
      if (nonEmptyTiers.length > 0) {
        standbyDivider = {
          y: sbY - NH / 2 - (vertical ? 26 : 30),
          x1: vertical
            ? Math.min(-160, sbStartX - NW / 2)
            : Math.min(pos.__client__.x, sbStartX - NW / 2),
          x2: vertical
            ? Math.max(160, sbStartX + (idleNodes.length - 1) * stepX + NW / 2)
            : Math.max(pos.__internet__.x, sbStartX + (idleNodes.length - 1) * stepX + NW / 2),
        };
      }
    }

    // Endpoints: Client & Internet (shown whenever at least 1 active chain exists)
    let nodesSvg = "";
    if (nonEmptyTiers.length > 0) {
      nodesSvg += `
        <g transform="translate(${pos.__client__.x}, ${pos.__client__.y})" filter="url(#topo-shadow)">
          <circle r="${ER}" fill="url(#topo-node-glass)" stroke="${outerStroke}" stroke-width="1.2"/>
          <g transform="translate(-8,-21)" fill="none" stroke="${accentPri}" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
            <rect x="2" y="2" width="12" height="9" rx="1.5"/><path d="M5 14h6"/>
          </g>
          <text y="6" text-anchor="middle" font-size="11.5" font-weight="630" fill="${txtPri}">客户端</text>
          <text y="19" text-anchor="middle" font-size="9.5" fill="${txtTer}">Entry</text>
        </g>
        <g transform="translate(${pos.__internet__.x}, ${pos.__internet__.y})" filter="url(#topo-shadow)">
          <circle r="${ER}" fill="url(#topo-node-glass)" stroke="${outerStroke}" stroke-width="1.2"/>
          <g transform="translate(-8,-21)" fill="none" stroke="${accentPri}" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
            <circle cx="8" cy="8" r="6.5"/><path d="M1.8 8h12.4M8 1.5a9.5 9.5 0 0 1 0 13M8 1.5a9.5 9.5 0 0 0 0 13"/>
          </g>
          <text y="6" text-anchor="middle" font-size="11.5" font-weight="630" fill="${txtPri}">Internet</text>
          <text y="19" text-anchor="middle" font-size="9.5" fill="${txtTer}">目标网络</text>
        </g>
      `;
    }

    // Subtle divider for idle/standby nodes not yet part of any chain
    if (standbyDivider) {
      const midX = (standbyDivider.x1 + standbyDivider.x2) / 2;
      nodesSvg += `
        <g opacity="0.72">
          <line x1="${standbyDivider.x1.toFixed(1)}" y1="${standbyDivider.y.toFixed(1)}" x2="${standbyDivider.x2.toFixed(1)}" y2="${standbyDivider.y.toFixed(1)}" stroke="${outerStroke}" stroke-dasharray="4 5" stroke-width="1"/>
          <text x="${midX.toFixed(1)}" y="${(standbyDivider.y - 8).toFixed(1)}" text-anchor="middle" font-size="10.5" font-weight="550" fill="${txtTer}">未加入链路的待命节点</text>
        </g>
      `;
    }

    // Enterprise Hardware Node Tiles in SVG (Roomy, High-Clarity Typography)
    for (const n of st.nodes) {
      const p = pos[n.name];
      if (!p) continue;
      const nt = latest.nodes?.[n.name] || { status: "offline" };
      const dotCol = nt.status === "online" ? topoPal.online : nt.status === "manual" ? topoPal.manual : topoPal.offline;
      const isSelected = APP.topoSelected?.kind === "node" && APP.topoSelected.id === n.name;
      const isIdle = !activeSet.has(n.name);
      const strokeCol = isSelected ? selectStroke : outerStroke;
      const tags = [];
      if (n.exit_snell) tags.push(`Snell${n.snell_ver}`);
      if (n.exit_ss) tags.push("SS2022");
      if (n.exit_wg) tags.push("WG");
      if (n.exit_wgtcp) tags.push("WG-TCP");
      const nameMax = vertical ? 11 : 13;
      const dispName = n.name.length > nameMax ? `${n.name.slice(0, nameMax - 1)}…` : n.name;
      const subTxt = n.pub
        ? fmtTopoIp(n.pub)
        : (n.lan ? `IX ${fmtTopoIp(n.lan)}` : "无公网入口");
      const metaTxt = tags.length
        ? tags.join(" · ")
        : `${MODE_LABELS[n.mode]} · ${fmtTopoIp(n.bb_ip, "-", true)}`;
      const subMax = vertical ? 18 : 22;
      const metaMax = vertical ? 20 : 25;

      nodesSvg += `
        <g transform="translate(${(p.x - NW / 2).toFixed(1)}, ${(p.y - NH / 2).toFixed(1)})" data-topo-click="node" data-topo-id="${esc(n.name)}" style="cursor:pointer;" filter="url(#topo-shadow)"${isIdle && !isSelected ? ' opacity="0.88"' : ""}>
          <rect width="${NW}" height="${NH}" rx="10" fill="url(#topo-node-glass)" stroke="${strokeCol}" stroke-width="${isSelected ? 2.1 : 1.15}"${isIdle && !isSelected ? ' stroke-dasharray="5 4"' : ""}/>
          <rect x="0.8" y="12" width="3.5" height="${NH - 24}" rx="1.75" fill="${dotCol}"/>
          <g transform="translate(15,15)" fill="none" stroke="${txtTer}" stroke-width="1.45" stroke-linecap="round" stroke-linejoin="round">
            <rect x="0.5" y="1" width="14" height="5.2" rx="1"/><rect x="0.5" y="8.4" width="14" height="5.2" rx="1"/>
            <circle cx="3.4" cy="3.6" r="0.8" fill="${dotCol}" stroke="none"/><circle cx="3.4" cy="11" r="0.8" fill="${dotCol}" stroke="none"/>
          </g>
          <text x="36" y="27" font-size="14" font-weight="650" fill="${txtPri}">${esc(dispName)}</text>
          <text x="${NW - 13}" y="26" text-anchor="end" font-size="11" fill="${txtTer}" font-family="ui-monospace,monospace">#${n.id}</text>
          <line x1="14" y1="38" x2="${NW - 13}" y2="38" stroke="${outerStroke}" stroke-opacity="0.5" stroke-width="0.9"/>
          <text x="15" y="56" font-size="11.8" fill="${txtTer}" font-family="ui-monospace,monospace">${esc(subTxt.slice(0, subMax))}</text>
          <text x="15" y="${NH - 14}" font-size="11.2" font-weight="600" fill="${tags.length ? accentPri : txtTer}">${esc(metaTxt.slice(0, metaMax))}</text>
        </g>
      `;
    }

    if (!isFinite(minX)) { minX = -200; minY = -120; maxX = 200; maxY = 120; }
    APP.topoBounds = { minX, minY, maxX, maxY };
    svg.setAttribute("viewBox", `0 0 ${stageW} ${stageH}`);
    svg.innerHTML = `${defsSvg}<g id="topo-viewport">${edgesSvg}${nodesSvg}${pillsSvg}</g>`;
    if (!APP.topoUserAdjusted) fitTopology();
    else applyTopoTransform();

    $$("[data-topo-click]", svg).forEach((el) => {
      el.addEventListener("click", (ev) => {
        ev.stopPropagation();
        APP.topoSelected = { kind: el.dataset.topoClick, id: el.dataset.topoId };
        setTopoInspector(true);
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
      box.innerHTML = `<div class="empty-state" style="padding:32px 12px;"><p>点击拓扑中的任意节点或链路连线查看详细信息</p></div>`;
      return;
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
            <div class="muted" style="font-size:12px;">${MODE_LABELS[n.mode]}管理 · 骨干 ${esc(fmtTopoIp(n.bb_ip, "-", true))}</div>
          </div>
          <span class="pill ${nt.status === "online" ? "green" : "red"}">${nt.status === "online" ? "在线" : "离线"}</span>
        </div>

        <div class="kv-list">
          <div class="kv-row"><span class="k">公网地址</span><span class="v mono">${esc(fmtTopoIp(n.pub, "无公网入口"))}</span></div>
          <div class="kv-row"><span class="k">内网 / IX</span><span class="v mono">${esc(fmtTopoIp(n.lan, "-"))}</span></div>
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
                    <td data-mobile="head">
                      <div style="display:flex;align-items:center;gap:8px;">
                        <span class="dot ${online ? "green pulse" : (n.mode === "manual" ? "amber" : "red")}"></span>
                        <div>
                          <strong>${esc(n.name)}</strong> <span class="mono muted">#${n.id}</span>
                          <div class="mono muted" style="font-size:11px;">${esc(n.bb_ip)}</div>
                        </div>
                      </div>
                    </td>
                    <td data-label="管理方式">
                      <div>
                        <span class="pill neutral">${MODE_LABELS[n.mode] || n.mode}</span>
                        ${n.relay_via ? `<div class="muted" style="font-size:11px;margin-top:2px;">中继→${esc(n.relay_via)}</div>` : ""}
                        ${n.ssh_jump ? `<div class="muted" style="font-size:11px;margin-top:2px;">跳板↗${esc(n.ssh_jump)}</div>` : ""}
                      </div>
                    </td>
                    <td data-label="公网 / IX 入口" class="mono" style="font-size:12px;">
                      <div>
                        <div>${n.pub ? esc(n.pub) : `<span class="muted">无公网入口</span>`}</div>
                        ${n.lan ? `<div style="color:var(--accent-amber);">IX: ${esc(n.lan)}</div>` : ""}
                      </div>
                    </td>
                    <td data-label="骨干隧道" class="mono" style="font-size:12px;">
                      <div>${n.wg ? `<span class="pill green">WG :${esc(n.wg_port)}</span> ${n.wg_tcp ? `<span class="pill violet">TCP :${esc(n.wg_tcp_port)}</span>` : ""}` : `<span class="muted">直转模式</span>`}</div>
                    </td>
                    <td data-label="落地协议"><div style="display:flex;flex-wrap:wrap;gap:4px;justify-content:flex-end;">${exits.join("") || `<span class="muted">-</span>`}</div></td>
                    <td data-label="同步状态">${syncBadge}</td>
                    <td data-mobile="actions" style="text-align:right;white-space:nowrap;">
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
                    <td data-mobile="head">
                      <div>
                        <strong>${esc(c.label)}</strong> <span class="muted mono" style="font-size:11.5px;">(${esc(c.name)})</span>
                        <div class="mono muted" style="font-size:11.5px;">${esc(c.effective_host)}:${esc(c.effective_port)} · ${esc(c.proto)}</div>
                      </div>
                    </td>
                    <td data-label="协议"><span class="pill ${svcColor}">${esc(c.svc_label)}</span></td>
                    <td data-label="转发通路" data-mobile="full">${ribbon}</td>
                    <td data-label="实时速率" class="num">
                      <div style="color:var(--chart-rx);font-weight:600;">↓ ${fmtBps(ct.dn_bps)}</div>
                      <div style="color:var(--chart-tx);font-size:11.5px;">↑ ${fmtBps(ct.up_bps)}</div>
                    </td>
                    <td data-label="设备 / 客户端">
                      ${(c.svc === "wg" || c.svc === "wgtcp")
                        ? `<button class="btn btn-sm" data-chain-clients="${esc(c.name)}">${c.clients.length} 台设备 · 管理</button>`
                        : `<span class="muted">共享凭据</span>`}
                    </td>
                    <td data-mobile="actions" style="text-align:right;white-space:nowrap;">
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
                    <td data-mobile="head" class="mono"><div><strong>${esc(fw.node)}</strong> :${esc(fw.listen_port)}</div></td>
                    <td data-label="协议"><span class="pill blue">${esc(pLbl)}</span></td>
                    <td data-label="转发目标" class="mono">${esc(fw.target_host)}:${esc(fw.target_port)}</td>
                    <td data-label="实时速率" class="num">
                      <span>
                        <span style="color:var(--chart-rx);font-weight:600;">↓ ${fmtBps(t.dn_bps)}</span>
                        <span class="muted" style="margin:0 5px;">/</span>
                        <span style="color:var(--chart-tx);">↑ ${fmtBps(t.up_bps)}</span>
                      </span>
                    </td>
                    <td data-label="累计流量" class="num">↑ ${fmtBytes(t.up_bytes)} · ↓ ${fmtBytes(t.dn_bytes)}</td>
                    <td data-mobile="actions" style="text-align:right;">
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
                const badge = n.sync_state === "synced" ? `<span class="pill green"><span class="dot green"></span>已同步</span>`
                  : n.sync_state === "syncing" ? `<span class="pill blue"><span class="dot green pulse"></span>被控端拉取中</span>`
                    : n.sync_state === "pending" ? `<span class="pill amber">有改动待同步</span>`
                      : `<span class="pill red">从未部署</span>`;
                return `
                  <tr>
                    <td data-mobile="head"><div><strong>${esc(n.name)}</strong> <span class="mono muted">${esc(n.pub || n.lan || "")}</span></div></td>
                    <td data-label="管理模式"><span class="pill neutral">${MODE_LABELS[n.mode]}</span></td>
                    <td data-label="同步状态">${badge}</td>
                    <td data-label="入站端口" class="num">${n.fw_count} 条规则</td>
                    <td data-mobile="actions" style="text-align:right;">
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
                    <td data-mobile="head"><strong>${esc(n.name)}</strong></td>
                    <td data-label="内核版本" class="mono" style="font-size:12px;">${esc(b.kernel || "-")}</td>
                    <td data-label="BBR 版本"><span class="pill ${b.ver === "bbr3" ? "violet" : b.ver ? "green" : "neutral"} mono">${esc(b.ver || "-")}</span></td>
                    <td data-label="拥塞算法"><span class="pill blue mono">${esc(b.cca || "-")}</span></td>
                    <td data-label="实时队列"><span class="pill cyan mono">${esc(b.qdisc || "-")}</span></td>
                    <td data-label="已应用方案"><span class="pill neutral">${esc(n.bbr_profile || b.profile || "未调优")}</span></td>
                    <td data-label="硬件规格" class="num muted">${b.cpus ? `${b.cpus}C · ${Math.round((b.mem_mb || 0) / 1024 * 10) / 10} GB` : "-"}</td>
                    <td data-mobile="actions" style="text-align:right;"><button class="btn btn-sm" data-bbr-rb="${esc(n.name)}">回滚</button></td>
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
    const activePal = getPalette();
    const proxyNames = { caddy: "Caddy 自动 HTTPS", nginx: "本机 Nginx 反代", external: "外部反向代理" };
    const proxyTxt = APP.domain
      ? `<span class="pill green">https://${esc(APP.domain)}</span>${APP.proxyMode ? ` <span class="pill neutral">${esc(proxyNames[APP.proxyMode] || APP.proxyMode)}</span>` : ""}`
      : (APP.tls ? '<span class="pill green">HTTPS TLS 1.2+</span>' : '<span class="pill blue">本地演示 / 回环模式</span>');

    const themeCards = PALETTE_ORDER.map((id) => {
      const p = PALETTES[id];
      const active = APP.palette === id;
      return `
        <button type="button" class="theme-card${active ? " active" : ""}" data-palette-pick="${esc(id)}" aria-pressed="${active}">
          <div class="theme-preview">
            <div class="theme-preview-half">
              ${p.lightSwatches.map((hex) => `<span style="background:${hex};"></span>`).join("")}
              <em class="theme-preview-tag light">浅色</em>
            </div>
            <div class="theme-preview-half">
              ${p.darkSwatches.map((hex) => `<span style="background:${hex};"></span>`).join("")}
              <em class="theme-preview-tag dark">深色</em>
            </div>
          </div>
          <div class="theme-card-head">
            <div class="theme-card-title">
              <span>${esc(p.name)}</span>
              <span class="theme-card-en">${esc(p.en)}</span>
              ${p.isDefault ? `<span class="pill blue">默认</span>` : ""}
            </div>
            <span class="theme-check" aria-hidden="true">
              <svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>
            </span>
          </div>
          <p class="theme-card-desc">${esc(p.desc)}</p>
        </button>
      `;
    }).join("");

    $("#view-root").innerHTML = `
      <div class="card" style="margin-bottom:16px;">
        <div class="card-head">
          <div>
            <h2 class="card-title">外观与主题 <span class="card-sub">每套主题均包含独立浅色与深色模式，实时生效</span></h2>
          </div>
          <div class="segmented" id="set-mode-seg">
            <button type="button" data-mode="light" class="${APP.theme === "light" ? "active" : ""}">浅色模式</button>
            <button type="button" data-mode="dark" class="${APP.theme === "dark" ? "active" : ""}">深色模式</button>
          </div>
        </div>
        <div class="card-body">
          <div class="theme-grid">${themeCards}</div>
        </div>
      </div>

      <div class="grid grid-2">
        <div class="card">
          <div class="card-head"><h2 class="card-title">控制台安全与访问信息</h2></div>
          <div class="card-body">
            <div class="kv-list" style="margin-top:0;">
              <div class="kv-row"><span class="k">控制端主机</span><span class="v mono">${esc(st.hostname)}</span></div>
              <div class="kv-row"><span class="k">系统版本</span><span class="v mono">v${esc(st.version)}</span></div>
              <div class="kv-row"><span class="k">访问方式</span><span class="v">${proxyTxt}</span></div>
              <div class="kv-row"><span class="k">被控端接入服务</span><span class="v mono">${st.server.enabled ? `${esc(st.server.host)}:${esc(st.server.port)}` : "未启用"}</span></div>
              <div class="kv-row"><span class="k">当前主题与外观</span><span class="v">${esc(activePal.name)} · ${APP.theme === "dark" ? "深色模式" : "浅色模式"}</span></div>
            </div>
            <div style="display:flex;flex-wrap:wrap;gap:10px;margin-top:18px;">
              <a class="btn btn-primary" href="/api/backup" download>下载拓扑数据备份 (.tar.gz)</a>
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

    $$("[data-palette-pick]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const pid = btn.dataset.palettePick;
        if (pid !== APP.palette) applyPalette(pid, true, true);
      });
    });
    $$("#set-mode-seg button").forEach((btn) => {
      btn.addEventListener("click", () => {
        const mode = btn.dataset.mode;
        if (mode !== APP.theme) applyTheme(mode);
      });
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
    applyPalette(APP.palette, false, false);
    applyTheme(APP.theme);

    // Navigation (Desktop Sidebar + Mobile Bottom Tab Bar + Mobile Drawer)
    $$(".nav-item").forEach((btn) => btn.addEventListener("click", () => navigate(btn.dataset.route)));
    $$("#mobile-tabbar .tab-item").forEach((btn) => btn.addEventListener("click", () => {
      const t = btn.dataset.tab;
      if (t === "__more__") openMobileMenu();
      else navigate(t);
    }));
    $("#btn-mobile-menu")?.addEventListener("click", openMobileMenu);
    $("#btn-sidebar-close")?.addEventListener("click", closeMobileMenu);
    $("#sidebar-backdrop")?.addEventListener("click", closeMobileMenu);
    $("#btn-theme").addEventListener("click", () => applyTheme(APP.theme === "dark" ? "light" : "dark"));
    $("#btn-refresh").addEventListener("click", () => { refreshAll(true); toast("已刷新实时数据", "info"); });
    $("#topbar-dirty").addEventListener("click", () => { navigate("deploy"); runJob("deploy", {}); });
    $("#drawer-close").addEventListener("click", closeDrawer);
    $("#drawer-backdrop").addEventListener("click", closeDrawer);
    window.addEventListener("keydown", (e) => {
      if (e.key === "Escape") {
        if (APP.drawerOpen) closeDrawer();
        if (APP.mobileMenuOpen) closeMobileMenu();
        if (APP.route === "topology" && APP.topoInspectorOpen) setTopoInspector(false);
      }
    });
    window.addEventListener("resize", () => {
      if (APP.route === "dashboard") drawTrafficChart();
      if (APP.route === "topology") { APP.topoUserAdjusted = false; renderTopology(); }
    });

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
      APP.domain = me.domain || "";
      APP.proxyMode = me.proxy_mode || "";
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
