(async function () {
  const WC = window.WC, T = WC.time, $ = (id) => document.getElementById(id);
  const query = new URLSearchParams(location.search);
  const pinned = query.get("t") ? new Date(query.get("t")) : null;
  const now = () => (pinned && !isNaN(pinned) ? pinned : new Date());
  const HOME = Intl.DateTimeFormat().resolvedOptions().timeZone;
  const q = (query.get("insets") || "").split(",").map(Number);
  let host = window.WC_HOST || (q.length === 4 ? { insets: { top: q[0], right: q[1], bottom: q[2], left: q[3] } } : {});

  // The Mac app hands over the user's own list; a typo there falls back to the built-in one.
  const own = window.CITIES_NATIVE, wrong = [];
  const cities = (Array.isArray(own) ? own : window.CITIES).filter((c) => {
    try { new Intl.DateTimeFormat("en", { timeZone: c.tz }); if (c.tz && isFinite(c.lat) && isFinite(c.lon)) return true; } catch {}
    wrong.push((c && c.name) || "a city");
    return false;
  });
  if (window.CITIES_NATIVE_ERROR || wrong.length) {
    $("notice").hidden = false;
    $("notice").textContent = window.CITIES_NATIVE_ERROR
      ? "cities.js has a typo, so this is the built-in list. Fix it and save to try again."
      : `Check the time zone or position of ${wrong.join(", ")} in cities.js.`;
  }
  const earth = await WC.earth.create($("earth"));
  const lines = $("lines"), ctx = lines.getContext("2d");
  let W, H, s, proj, band, dpr, spots = [], shapes = [];

  // Miller y in radians. The frame starts at 82 N and runs as far south as the screen has room for.
  const my = (lat) => 1.25 * Math.log(Math.tan(Math.PI / 4 + (0.4 * lat * Math.PI) / 180));
  const NORTH = 82, LEFT = -169;

  function layout() {
    W = innerWidth; H = innerHeight; dpr = devicePixelRatio || 1;
    s = Math.max(0.85, Math.min(1.45, 1 + (W / 1512 - 1) * 0.5));
    document.documentElement.style.setProperty("--s", s.toFixed(3));
    const inset = { top: 0, bottom: 0, ...(host.insets || {}) };
    const k = W / (2 * Math.PI), room = H - inset.top - inset.bottom * 0.75;
    const tall = Math.min(Math.max(room, (my(NORTH) - my(-57)) * k), (my(NORTH) - my(-69)) * k);
    const top = inset.top + (room - tall) / 2;
    proj = WC.projection({ width: W, top, lonLeft: LEFT, latTop: NORTH });
    band = [top, top + tall];
    earth.resize({ width: W, height: H, dpr, proj, band });
    lines.width = Math.round(W * dpr); lines.height = Math.round(H * dpr);
    spots = cities.map((c) => ({ c, x: proj.x(c.lon), y: proj.y(c.lat) }));
    shapes = WC.geo.countries.map((c) => ({ name: c.n, path: trace(c.r, true) }));
    borders = trace(WC.geo.borders, false);
    $("notice").style.top = `${inset.top + 12}px`;
    $("hours").style.top = `${Math.min(band[1] - 8 * s, H - inset.bottom - 24 * s)}px`;
  }
  let borders;
  function trace(rings, close) {
    const p = new Path2D();
    for (const r of rings) {
      let px;
      for (let i = 0; i < r.length; i += 2) {
        const x = proj.x(r[i]), y = proj.y(r[i + 1]);
        if (i === 0 || Math.abs(x - px) > W / 2) p.moveTo(x, y); else p.lineTo(x, y);
        px = x;
      }
      if (close) p.closePath();
    }
    return p;
  }

  let hot = null; // { city } or { country }
  function drawLines() {
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, W, H);
    ctx.lineJoin = "round";
    ctx.strokeStyle = "rgba(4,6,9,.34)"; ctx.lineWidth = 1.8 * s; ctx.stroke(borders);
    ctx.strokeStyle = "rgba(244,236,222,.42)"; ctx.lineWidth = 0.6 * s;
    ctx.stroke(borders);
    if (hot && hot.shape) {
      ctx.fillStyle = "rgba(233,226,214,.07)"; ctx.fill(hot.shape.path, "evenodd");
      ctx.strokeStyle = "rgba(240,232,216,.62)"; ctx.lineWidth = 0.8 * s; ctx.stroke(hot.shape.path);
    }
    for (const p of spots) {
      const on = hot && hot.spot === p;
      ctx.beginPath(); ctx.arc(p.x, p.y, (on ? 3.2 : 1.35) * s, 0, 7);
      ctx.fillStyle = on ? "#fff" : "rgba(255,244,226,.88)";
      ctx.shadowColor = "rgba(0,0,0,.9)"; ctx.shadowBlur = 4 * dpr; ctx.fill(); ctx.shadowBlur = 0;
      if (on) { ctx.beginPath(); ctx.arc(p.x, p.y, 9 * s, 0, 7); ctx.strokeStyle = "rgba(255,250,240,.8)"; ctx.lineWidth = 1 * s; ctx.stroke(); }
    }
    // Same fall-off as the picture, so lines sink into the dark with it.
    const e = (band[1] - band[0]) * 0.17, g = ctx.createLinearGradient(0, 0, 0, H), at = (y) => Math.max(0, Math.min(1, y / H));
    g.addColorStop(at(band[0]), "rgba(0,0,0,0)"); g.addColorStop(at(band[0] + e), "#000");
    g.addColorStop(at(band[1] - e), "#000"); g.addColorStop(at(band[1]), "rgba(0,0,0,0)");
    ctx.globalCompositeOperation = "destination-in"; ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
    ctx.globalCompositeOperation = "source-over";
  }

  function pointer(x, y) {
    let next = null;
    if (x != null) {
      let best = 20 * s, spot = null;
      for (const p of spots) { const d = Math.hypot(p.x - x, p.y - y); if (d < best) { best = d; spot = p; } }
      const hx = spot ? spot.x : x, hy = spot ? spot.y : y;
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      const probe = (sh) => ctx.isPointInPath(sh.path, hx, hy, "evenodd");
      const shape = hot && hot.shape && probe(hot.shape) ? hot.shape : shapes.find(probe) || null;
      if (spot || shape) next = { spot, shape, x, y };
    }
    const changed = (hot && hot.spot) !== (next && next.spot) || (hot && hot.shape) !== (next && next.shape);
    hot = next;
    if (changed) drawLines();
    label();
  }

  function apart(date, tz) {
    const d = T.difference(date, tz, HOME);
    if (!d) return "same time as you";
    const h = Math.floor(Math.abs(d) / 60), m = Math.abs(d) % 60;
    return `${h ? h + " h" : ""}${h && m ? " " : ""}${m ? m + " min" : ""} ${d > 0 ? "ahead of you" : "behind you"}`;
  }
  // Cities marked "always" in cities.js keep their time on the map.
  const pins = cities.filter((c) => c.always).map((c) => {
    const root = document.createElement("div"), name = document.createElement("b"), time = document.createElement("time");
    root.className = /left/.test(c.always) ? "left" : "right";
    name.textContent = c.name;
    root.append(name, time);
    $("pinned").append(root);
    return { c, root, time };
  });
  function drawPins(date) {
    for (const { c, root, time } of pins) {
      const k = T.clock(date, c.tz), x = proj.x(c.lon), y = proj.y(c.lat), gap = 9 * s;
      time.textContent = `${k.hm} ${k.ampm}`;
      root.style.left = `${/left/.test(c.always) ? x - gap - root.offsetWidth : x + gap}px`;
      root.style.top = `${/below/.test(c.always) ? y + 1 * s : y - root.offsetHeight / 2}px`;
    }
  }
  function label() {
    $("pinned").className = hot && hot.spot ? "quiet" : "";
    for (const p of pins) p.root.classList.toggle("same", !!(hot && hot.spot && hot.spot.c === p.c));
    const tag = $("tag"), [name, time, more] = tag.children;
    tag.hidden = !hot;
    if (!hot) return;
    const date = now();
    if (hot.spot) {
      const c = hot.spot.c, l = T.local(date, c.tz), k = T.clock(date, c.tz);
      name.textContent = c.name; time.textContent = `${k.hm} ${k.ampm}`;
      more.textContent = `${l.weekdayShort}, ${apart(date, c.tz)}`;
    } else { name.textContent = hot.shape.name; time.textContent = ""; more.textContent = ""; }
    const ax = hot.spot ? hot.spot.x : hot.x, ay = hot.spot ? hot.spot.y : hot.y, gap = 18 * s;
    const flip = ax + gap + tag.offsetWidth > W - 16;
    tag.className = flip ? "right" : "";
    tag.style.left = `${flip ? ax - gap - tag.offsetWidth : ax + gap}px`;
    tag.style.top = `${Math.max(band[0] + 8, ay - tag.offsetHeight / 2)}px`;
  }

  function drawHours(date) {
    const utc = date.getUTCHours() + date.getUTCMinutes() / 60, frag = document.createDocumentFragment();
    for (let h = 0; h < 24; h++) {
      const n = document.createElement("span");
      n.textContent = h === 0 ? "midnight" : h === 12 ? "noon" : `${h % 12} ${h < 12 ? "am" : "pm"}`;
      if (h % 12 === 0) n.className = "main";
      n.style.left = `${proj.x((h - utc) * 15)}px`;
      frag.appendChild(n);
    }
    $("hours").replaceChildren(frag);
  }

  let timer, stopped = false;
  function tick() {
    clearTimeout(timer);
    if (stopped) return;
    const d = now();
    earth.render(d); drawHours(d); drawPins(d); label();
    if (!pinned) timer = setTimeout(tick, 60050 - (Date.now() % 60000));
  }
  function refresh() { layout(); hot = null; drawLines(); tick(); }
  window.WC_APP = {
    host(n) { host = n || {}; refresh(); },
    pause() { stopped = true; clearTimeout(timer); pointer(null); },
    resume() { stopped = false; refresh(); },
    pointer, refresh,
    // One up-to-date frame with nothing highlighted, for the lock screen.
    still() {
      const was = stopped;
      stopped = false; pointer(null); tick();
      if (was) { stopped = true; clearTimeout(timer); }
    },
  };
  let r; addEventListener("resize", () => { clearTimeout(r); r = setTimeout(refresh, 80); });
  addEventListener("mousemove", (e) => pointer(e.clientX, e.clientY));
  document.addEventListener("mouseleave", () => pointer(null));
  await Promise.all(["200", "300", "450"].map((w) => document.fonts.load(`${w} 40px "Anek Latin"`))).catch(() => {});
  refresh();
  const demo = query.get("hover") && spots.find((p) => p.c.name === query.get("hover"));
  if (demo) pointer(demo.x, demo.y);
})();
