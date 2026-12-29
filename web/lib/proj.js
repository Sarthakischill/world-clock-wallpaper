// Miller cylindrical projection, cut through the mid-Atlantic so the Pacific is the middle of the map.
(function () {
  const WC = (window.WC = window.WC || {});
  const R = Math.PI / 180;
  const my = (lat) => 1.25 * Math.log(Math.tan(Math.PI / 4 + 0.4 * lat * R));
  const inv = (y) => (Math.atan(Math.exp(y / 1.25)) - Math.PI / 4) / (0.4 * R);

  // width: CSS px that 360 degrees of longitude cover. top: CSS y of latTop. lonLeft: longitude at x = 0.
  WC.projection = function ({ width, top = 0, lonLeft = -30, latTop = 77 }) {
    const k = width / (2 * Math.PI); // CSS px per radian
    const y0 = my(latTop);
    const wrap = (lon) => (((lon - lonLeft) % 360) + 360) % 360;
    return {
      width, top, lonLeft, latTop, k,
      x: (lon) => (wrap(lon) / 360) * width,
      y: (lat) => top + (y0 - my(lat)) * k,
      lon: (x) => ((((lonLeft + (x / width) * 360) + 180) % 360) + 360) % 360 - 180,
      lat: (y) => Math.max(-90, Math.min(90, inv(y0 - (y - top) / k))),
    };
  };
})();
