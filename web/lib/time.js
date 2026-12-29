// Where the sun is, what time it is for someone, and what they are probably doing. Pure functions of a date.
(function () {
  const WC = (window.WC = window.WC || {});
  const R = Math.PI / 180;
  const MIN = 60000;
  const DAY = 1440; // minutes
  const mod = (a, n) => ((a % n) + n) % n;

  // ---------------------------------------------------------------- sun

  // NOAA solar calculator (Meeus, low accuracy; about 0.01 degrees for this century).
  function sun(date) {
    const ms = +date;
    const T = (ms / 86400000 + 2440587.5 - 2451545) / 36525;
    const L = mod(280.46646 + T * (36000.76983 + T * 0.0003032), 360); // mean longitude
    const M = (357.52911 + T * (35999.05029 - T * 0.0001537)) * R; // mean anomaly
    const e = 0.016708634 - T * (0.000042037 + T * 0.0000001267);
    const centre =
      Math.sin(M) * (1.914602 - T * (0.004817 + T * 0.000014)) +
      Math.sin(2 * M) * (0.019993 - T * 0.000101) +
      Math.sin(3 * M) * 0.000289;
    const node = (125.04 - 1934.136 * T) * R;
    const lambda = (L + centre - 0.00569 - 0.00478 * Math.sin(node)) * R; // apparent longitude
    const eps = (23 + (26 + (21.448 - T * (46.815 + T * (0.00059 - T * 0.001813))) / 60) / 60 + 0.00256 * Math.cos(node)) * R;
    const L2 = 2 * L * R;
    const y = Math.tan(eps / 2) ** 2;
    const eot = // minutes, sundial minus clock
      (4 / R) *
      (y * Math.sin(L2) - 2 * e * Math.sin(M) + 4 * e * y * Math.sin(M) * Math.cos(L2) -
        0.5 * y * y * Math.sin(2 * L2) - 1.25 * e * e * Math.sin(2 * M));
    const utc = mod(ms / MIN, DAY);
    return {
      lat: Math.asin(Math.sin(eps) * Math.sin(lambda)) / R,
      lon: mod(180 - (utc + eot) / 4 + 180, 360) - 180,
    };
  }

  // Degrees past local solar noon, in [-180, 180).
  const hourAngle = (s, lon) => mod(lon - s.lon + 180, 360) - 180;

  function altitudeFrom(s, lat, lon) {
    const v =
      Math.sin(lat * R) * Math.sin(s.lat * R) +
      Math.cos(lat * R) * Math.cos(s.lat * R) * Math.cos(hourAngle(s, lon) * R);
    return Math.asin(Math.max(-1, Math.min(1, v))) / R;
  }

  const altitude = (date, lat, lon) => altitudeFrom(sun(date), lat, lon);
  const rising = (date, lat, lon) => hourAngle(sun(date), lon) < 0;

  function sky(date, lat, lon) {
    const s = sun(date);
    const a = altitudeFrom(s, lat, lon);
    if (a < -9) return 'night';
    if (a > 7) return 'day';
    return hourAngle(s, lon) < 0 ? 'dawn' : 'dusk';
  }

  // ---------------------------------------------------------------- clocks

  const zones = new Map(); // tz -> { format, slot, offset }

  function zone(tz) {
    let z = zones.get(tz);
    if (z) return z;
    const make = (timeZone) =>
      new Intl.DateTimeFormat('en-US', {
        timeZone, calendar: 'gregory', numberingSystem: 'latn', hourCycle: 'h23',
        year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric',
      });
    let format;
    try {
      if (!tz) throw new RangeError('missing');
      format = make(tz);
    } catch (err) {
      // A typo in people.js must not blank the whole wallpaper.
      if (typeof console !== 'undefined') console.warn('Unknown time zone "' + tz + '", using UTC');
      format = make('UTC');
    }
    z = { format, slot: NaN, offset: 0 };
    zones.set(tz, z);
    return z;
  }

  // Minutes east of UTC. Zones only change on quarter hours, so one Intl call is good for that quarter hour.
  function offsetAt(ms, tz) {
    const z = zone(tz);
    const slot = Math.floor(ms / (15 * MIN));
    if (slot === z.slot) return z.offset;
    const p = {};
    for (const { type, value } of z.format.formatToParts(ms)) p[type] = +value;
    const wall = Date.UTC(p.year, p.month - 1, p.day, p.hour % 24, p.minute, p.second);
    z.offset = Math.round((wall - Math.floor(ms / 1000) * 1000) / MIN);
    z.slot = slot;
    return z.offset;
  }

  const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

  function local(date, tz) {
    const offset = offsetAt(+date, tz);
    const d = new Date(+date + offset * MIN); // read with getUTC*: the wall clock there
    const h = d.getUTCHours();
    const m = d.getUTCMinutes();
    return {
      h, m, s: d.getUTCSeconds(), minutes: h * 60 + m,
      weekday: d.getUTCDay(), weekdayShort: WEEKDAYS[d.getUTCDay()],
      dateKey: d.toISOString().slice(0, 10), offset,
    };
  }

  function clock(date, tz) {
    const { h, m } = local(date, tz);
    return { hm: (h % 12 || 12) + ':' + String(m).padStart(2, '0'), ampm: h < 12 ? 'am' : 'pm' };
  }

  const difference = (date, tz, homeTz) => offsetAt(+date, tz) - offsetAt(+date, homeTz);

  WC.time = { sun, altitude, rising, sky, local, clock, difference };
})();
