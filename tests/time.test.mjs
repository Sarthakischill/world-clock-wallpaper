// node --test tests/
import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';

const code = readFileSync(new URL('../web/lib/time.js', import.meta.url), 'utf8');
const warnings = [];
function load() {
  const window = {};
  vm.runInNewContext(code, { window, console: { warn: (m) => warnings.push(m) } });
  return window.WC.time;
}
const T = load();
const at = (iso) => new Date(iso);
const plus = (date, minutes) => new Date(+date + minutes * 60000);
const near = (got, want, tol, what) => assert.ok(Math.abs(got - want) <= tol, `${what}: got ${got}, want ${want} +-${tol}`);
const same = (got, want, what) => assert.deepEqual(JSON.parse(JSON.stringify(got)), want, what); // other realm

const CHI = 'America/Chicago';
const KOL = 'Asia/Kolkata';
const MNL = 'Asia/Manila';

test('subsolar latitude at published solstices and equinoxes', () => {
  for (const [iso, lat] of [
    ['2026-03-20T14:46:00Z', 0], ['2026-06-21T08:24:00Z', 23.44], ['2026-09-23T00:05:00Z', 0], ['2026-12-21T20:50:00Z', -23.44],
    ['2027-03-20T20:25:00Z', 0], ['2027-06-21T14:11:00Z', 23.44], ['2027-09-23T06:02:00Z', 0], ['2027-12-22T02:42:00Z', -23.44],
  ]) near(T.sun(at(iso)).lat, lat, 0.02, iso);
  near(T.sun(at('1992-10-13T00:00:00Z')).lat, -7.785, 0.01, 'Meeus example 25.a');
});

test('subsolar longitude carries the equation of time', () => {
  // At 12:00 UTC the sun is over -EoT/4 degrees. 0.3 degrees is 1.2 minutes.
  for (const [day, eot] of [
    ['2026-11-03', 16.4], ['2026-02-11', -14.2], ['2026-05-14', 3.65], ['2026-07-26', -6.5],
    ['2026-04-15', 0], ['2026-06-13', 0], ['2026-09-01', 0], ['2026-12-25', 0],
  ]) near(T.sun(at(day + 'T12:00:00Z')).lon, -eot / 4, 0.15, day);
  near(T.sun(at('1992-10-13T00:00:00Z')).lon, 180 - 13.71 / 4, 0.02, 'Meeus example 28.a');
  for (let m = 0; m < 1440; m += 5) {
    const { lon } = T.sun(plus(at('2026-11-03T00:00:00Z'), m));
    assert.ok(lon >= -180 && lon < 180, `lon ${lon}`);
    near(((lon - (180 - m / 4 - 4.1) + 540) % 360) - 180, 0, 0.1, `minute ${m}`);
  }
});

test('altitude, rising and sky', () => {
  // London, longest day: sunrise 04:43 BST, sunset 21:21 BST. The sun's centre is then 0.83 below.
  near(T.altitude(at('2026-06-21T03:43:00Z'), 51.5, -0.13), -0.83, 0.2, 'London sunrise');
  near(T.altitude(at('2026-06-21T20:21:00Z'), 51.5, -0.13), -0.83, 0.2, 'London sunset');
  const noon = at('2026-12-21T12:00:00Z');
  const s = T.sun(noon);
  near(T.altitude(noon, s.lat, s.lon), 90, 1e-4, 'overhead');
  near(T.altitude(noon, -s.lat, s.lon + 180), -90, 1e-4, 'underfoot');
  near(T.altitude(noon, 51.5, s.lon), 90 - 51.5 + s.lat, 1e-6, 'local noon');
  assert.equal(T.rising(noon, 0, s.lon - 1), true);
  assert.equal(T.rising(noon, 0, s.lon + 1), false);
  assert.equal(T.rising(noon, 0, 170), false);
  assert.equal(T.rising(noon, 0, -170), true);
  assert.equal(T.sky(at('2026-12-29T14:00:00Z'), 30.63, -97.68), 'dawn'); // Texas, 8:00
  assert.equal(T.sky(at('2026-12-29T18:30:00Z'), 30.63, -97.68), 'day');
  assert.equal(T.sky(at('2026-12-29T23:45:00Z'), 30.63, -97.68), 'dusk');
  assert.equal(T.sky(at('2026-12-29T06:00:00Z'), 30.63, -97.68), 'night');
  // Thresholds, and the order of the four states through a day, across the map.
  for (const lat of [-34, 0, 22.5, 51.5]) for (const lon of [-179, -97, 0, 79, 180]) {
    let previous = null;
    for (let m = 0; m <= 1440; m += 3) {
      const d = plus(at('2026-03-05T00:00:00Z'), m);
      const a = T.altitude(d, lat, lon);
      const k = T.sky(d, lat, lon);
      assert.equal(k, a < -9 ? 'night' : a > 7 ? 'day' : T.rising(d, lat, lon) ? 'dawn' : 'dusk');
      if (previous && previous !== k) assert.ok(['night dawn', 'dawn day', 'day dusk', 'dusk night'].includes(`${previous} ${k}`), `${previous} ${k}`);
      previous = k;
    }
  }
});

test('offsets, including every US clock change of 2026 and 2027', () => {
  const off = (iso, tz) => T.local(at(iso), tz).offset;
  for (const [iso, before, after] of [
    ['2026-03-08T08:00:00Z', -360, -300], ['2026-11-01T07:00:00Z', -300, -360],
    ['2027-03-14T08:00:00Z', -360, -300], ['2027-11-07T07:00:00Z', -300, -360],
  ]) {
    assert.equal(off(+at(iso) - 1000, CHI), before, iso);
    assert.equal(off(iso, CHI), after, iso);
    assert.equal(off(+at(iso) - 1000, CHI), before, iso + ' again, after the cache moved on');
  }
  for (const iso of ['2026-01-01T00:00:00Z', '2026-07-01T12:34:56Z', '2027-12-31T23:59:59Z']) {
    assert.equal(off(iso, KOL), 330);
    assert.equal(off(iso, MNL), 480);
  }
  assert.equal(off('2026-07-01T00:00:00Z', 'Asia/Kathmandu'), 345);
  assert.equal(off('2026-01-01T00:00:00Z', 'Pacific/Auckland'), 780);
  assert.equal(T.difference(at('2026-12-29T14:00:00Z'), CHI, KOL), -690);
  assert.equal(T.difference(at('2026-07-01T14:00:00Z'), CHI, KOL), -630);
  assert.equal(T.difference(at('2026-07-01T14:00:00Z'), MNL, KOL), 150);
  assert.equal(T.difference(at('2026-07-01T14:00:00Z'), KOL, KOL), 0);
});

test('local and clock, including midnight, noon and new year', () => {
  same(T.local(at('2026-12-29T14:05:09Z'), KOL), {
    h: 19, m: 35, s: 9, minutes: 1175, weekday: 2, weekdayShort: 'Tue', dateKey: '2026-12-29', offset: 330 });
  same(T.local(at('2026-12-31T18:30:00Z'), KOL), {
    h: 0, m: 0, s: 0, minutes: 0, weekday: 5, weekdayShort: 'Fri', dateKey: '2027-01-01', offset: 330 });
  assert.equal(T.local(at('2028-02-29T12:00:00Z'), MNL).dateKey, '2028-02-29');
  const clock = (iso, tz) => { const c = T.clock(at(iso), tz); return c.hm + c.ampm; };
  assert.equal(clock('2026-12-28T18:30:00Z', KOL), '12:00am');
  assert.equal(clock('2026-12-28T19:29:59Z', KOL), '12:59am');
  assert.equal(clock('2026-12-28T20:02:00Z', KOL), '1:32am');
  assert.equal(clock('2026-12-29T06:30:00Z', KOL), '12:00pm');
  assert.equal(clock('2026-12-29T18:29:00Z', KOL), '11:59pm');
  for (let m = 0; m < 1440; m++) {
    const l = T.local(plus(at('2026-12-28T18:30:00Z'), m), KOL);
    assert.equal(l.h, Math.floor(m / 60));
    assert.equal(l.minutes, m);
  }
  assert.equal(clock('2026-03-08T07:59:00Z', CHI), '1:59am');
  assert.equal(clock('2026-03-08T08:00:00Z', CHI), '3:00am');
});

test('an unknown time zone falls back to UTC and says so', () => {
  assert.equal(T.local(at('2026-12-29T14:00:00Z'), 'Asia/Klokata').h, 14);
  assert.equal(warnings.length, 1);
  assert.match(warnings[0], /Klokata/);
});
