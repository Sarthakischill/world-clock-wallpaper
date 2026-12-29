// Satellite Earth lit by the real sun. NASA Blue Marble (December) by day, NASA Black Marble by night.
(function () {
  const WC = (window.WC = window.WC || {});

  const VERT = `#version 300 es
  void main() { vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }`;

  const FRAG = `#version 300 es
  precision highp float;
  uniform sampler2D uDay, uNight, uRelief, uClouds;
  uniform float uDrift;
  uniform vec2 uSize;        // device px
  uniform float uDpr, uK, uTop, uY0, uLonLeft;
  uniform vec2 uBand;        // CSS y of the picture's top and bottom edge
  uniform vec3 uSun;
  out vec4 outColor;
  const float PI = 3.14159265;

  float hash(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
  float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

  void main() {
    vec2 px = vec2(gl_FragCoord.x, uSize.y - gl_FragCoord.y) / uDpr;
    float my = uY0 - (px.y - uTop) / uK;
    float lat = (atan(exp(my / 1.25)) - PI / 4.0) / 0.4;
    float lon = uLonLeft + px.x / uK;
    vec2 uv = vec2(lon / (2.0 * PI) + 0.5, 0.5 - lat / PI);
    lat = clamp(lat, -PI / 2.0, PI / 2.0);

    // Explicit gradients: no seam where longitude wraps.
    vec2 dx = vec2(1.0 / (uK * uDpr * 2.0 * PI), 0.0);
    vec2 dy = vec2(0.0, max(cos(lat), 0.2) / (uK * uDpr * PI));
    vec3 raw = textureGrad(uDay, uv, dx, dy).rgb;
    vec3 day = pow(raw, vec3(2.2));
    vec3 lit = pow(textureGrad(uNight, uv, dx, dy).rgb, vec3(2.2));
    vec3 halo = pow(textureLod(uNight, uv, 3.6).rgb, vec3(2.2));
    vec3 wide = pow(textureLod(uNight, uv, 5.2).rgb, vec3(2.2));

    // Local frame, and terrain that really catches the light.
    float cl = cos(lat), sl = sin(lat), co = cos(lon), so = sin(lon);
    vec3 n = vec3(cl * co, cl * so, sl);
    vec3 east = vec3(-so, co, 0.0), north = vec3(-sl * co, -sl * so, cl);
    vec2 e = vec2(1.0 / 2048.0, 1.0 / 1024.0);
    float hx = texture(uRelief, uv + vec2(e.x, 0.0)).r - texture(uRelief, uv - vec2(e.x, 0.0)).r;
    float hy = texture(uRelief, uv - vec2(0.0, e.y)).r - texture(uRelief, uv + vec2(0.0, e.y)).r;
    vec3 bump = normalize(n - (east * hx / max(cl, 0.25) + north * hy) * 2.6);

    float s = dot(n, uSun);                      // sine of the sun's altitude
    float slope = dot(bump, uSun) - s;
    float alt = degrees(asin(clamp(s, -1.0, 1.0)));

    // Grade: water goes to cold steel, land to dust and stone.
    float water = smoothstep(0.015, 0.06, raw.b - raw.r) * (1.0 - smoothstep(0.42, 0.62, luma(raw)));
    float L = luma(day);
    vec3 land = mix(vec3(L), day, 0.66) * vec3(1.07, 0.98, 0.86);
    land = pow(land, vec3(1.12)) * 1.25;
    vec3 sea = vec3(0.008, 0.027, 0.041) + vec3(0.30, 0.66, 0.78) * L * 0.42;
    vec3 ground = mix(land, sea, water);

    float sunUp = mix(smoothstep(-2.0, 32.0, alt), smoothstep(-8.0, 20.0, alt), water);
    vec3 beam = mix(vec3(1.0, 0.40, 0.13), vec3(1.0, 0.95, 0.88), smoothstep(0.0, 24.0, alt));
    float shade = clamp(1.0 + slope * mix(5.5, 2.2, sunUp), 0.25, 2.2);
    vec3 col = ground * beam * sunUp * mix(shade, 1.0, water) * 1.05;

    // Light raking through the air along the terminator: gold on land, rose to violet over water.
    float glow = exp(-pow((alt - 3.0) / 7.0, 2.0));
    float rose = exp(-pow((alt + 1.0) / 6.0, 2.0));
    float violet = exp(-pow((alt + 8.0) / 7.0, 2.0));
    vec3 air = vec3(0.0110, 0.0062, 0.0040) * glow + vec3(0.0125, 0.0050, 0.0066) * rose + vec3(0.0040, 0.0036, 0.0110) * violet;
    col += ground * vec3(1.0, 0.42, 0.14) * glow * shade * 0.50;
    col += air;

    // Sun on open water.
    float spec = pow(max(s, 0.0), 9.0) * water;
    col += vec3(0.24, 0.32, 0.34) * spec * 0.055;

    // Night: moonlit ground, then cities.
    float dark = 1.0 - smoothstep(-9.0, 2.0, alt);
    col += (mix(vec3(L), day, 0.25) * vec3(0.26, 0.38, 0.64) * 0.15 * mix(1.0 + hx * 5.0, 1.0, water) + vec3(0.0019, 0.0034, 0.0064)) * dark;

    // Clouds: they shade the ground, catch the sunset, and glow faintly by moonlight.
    vec2 cuv = uv + vec2(uDrift, 0.0);
    vec2 toSun = vec2(dot(uSun, east), -dot(uSun, north));
    toSun = toSun / max(length(toSun), 0.001) * vec2(1.0, 2.0);
    float c = textureGrad(uClouds, cuv, dx, dy).r;
    float ahead = textureLod(uClouds, cuv + toSun * 0.0022, 1.0).r;
    float cover = smoothstep(0.06, 0.95, c) * mix(0.62, 0.85, water);
    col *= 1.0 - smoothstep(0.1, 0.9, ahead) * 0.38 * smoothstep(-2.0, 12.0, alt);
    float relief = clamp(1.0 + (c - ahead) * 1.1, 0.45, 1.6);
    vec3 dusk = mix(vec3(0.62, 0.20, 0.24), vec3(1.0, 0.50, 0.20), smoothstep(-3.0, 6.0, alt));
    vec3 cloudLight = mix(dusk, vec3(0.93, 0.95, 0.98), smoothstep(4.0, 26.0, alt)) * mix(0.34, 0.56, smoothstep(0.0, 34.0, alt)) * smoothstep(-9.0, 5.0, alt);
    vec3 cloud = cloudLight * relief + vec3(0.012, 0.018, 0.034) * dark;
    col = mix(col, cloud, cover);

    float bright = max(luma(lit) - 0.030, 0.0);
    float warm = max(lit.r - lit.b * 0.62, 0.0);
    vec3 sodium = vec3(1.0, 0.56, 0.22);
    vec3 cities = sodium * (bright * 1.7 + warm * 0.95) + vec3(1.0, 0.84, 0.60) * bright * bright * 2.4;
    cities += sodium * (max(luma(halo) - 0.020, 0.0) * 0.95 + max(luma(wide) - 0.016, 0.0) * 0.60);
    col += cities * dark * (1.0 - cover * 0.65);

    // Filmic shoulder, vignette, widescreen fall-off, grain.
    col = (col * (2.51 * col + 0.03)) / (col * (2.43 * col + 0.59) + 0.14);
    vec2 q = px / (uSize / uDpr) - 0.5;
    col *= 1.0 - dot(q, q) * 0.62;
    float edge = (uBand.y - uBand.x) * 0.17;
    col *= smoothstep(uBand.x, uBand.x + edge, px.y) * (1.0 - smoothstep(uBand.y - edge, uBand.y, px.y));
    col = pow(max(col, 0.0), vec3(1.0 / 2.2));
    float g = hash(gl_FragCoord.xy) + hash(gl_FragCoord.xy + 17.3) - 1.0;
    col += g * (0.012 + 0.020 * luma(col));
    outColor = vec4(max(col, vec3(0.012, 0.014, 0.018)), 1.0);
  }`;

  const load = (src) => new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = no; i.src = src; });

  WC.earth = {
    async create(canvas) {
      const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, powerPreference: "low-power" });
      if (!gl) throw new Error("WebGL 2 is not available");
      const names = ["day", "night", "relief", "clouds"];
      let prog, U, geom, last;

      // Pictures are decoded for the upload and then let go: they are big.
      async function setup() {
        const images = await Promise.all(names.map((n) => load(WC.tex[n])));
        const sh = (type, src) => {
          const o = gl.createShader(type); gl.shaderSource(o, src); gl.compileShader(o);
          if (!gl.getShaderParameter(o, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(o));
          return o;
        };
        prog = gl.createProgram();
        gl.attachShader(prog, sh(gl.VERTEX_SHADER, VERT)); gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, FRAG));
        gl.linkProgram(prog); gl.useProgram(prog);
        gl.bindVertexArray(gl.createVertexArray());
        U = (n) => gl.getUniformLocation(prog, n);
        images.forEach((img, i) => {
          gl.activeTexture(gl.TEXTURE0 + i);
          gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
          const grey = i > 1;
          gl.texImage2D(gl.TEXTURE_2D, 0, grey ? gl.R8 : gl.RGB8, grey ? gl.RED : gl.RGB, gl.UNSIGNED_BYTE, img);
          gl.generateMipmap(gl.TEXTURE_2D);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
          gl.uniform1i(U(["uDay", "uNight", "uRelief", "uClouds"][i]), i);
        });
      }
      await setup();
      canvas.addEventListener("webglcontextlost", (e) => e.preventDefault());
      canvas.addEventListener("webglcontextrestored", async () => { await setup(); if (last) api.render(last); });

      const api = {
        resize(g) {
          geom = g;
          const w = Math.round(g.width * g.dpr), h = Math.round(g.height * g.dpr);
          if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
        },
        render(date) {
          last = date;
          if (!geom || gl.isContextLost()) return;
          const { proj, dpr, band } = geom, r = Math.PI / 180, sun = WC.time.sun(date);
          gl.viewport(0, 0, canvas.width, canvas.height);
          gl.uniform2f(U("uSize"), canvas.width, canvas.height);
          gl.uniform1f(U("uDpr"), dpr); gl.uniform1f(U("uK"), proj.k); gl.uniform1f(U("uTop"), proj.top);
          gl.uniform1f(U("uY0"), 1.25 * Math.log(Math.tan(Math.PI / 4 + 0.4 * proj.latTop * r)));
          gl.uniform1f(U("uLonLeft"), proj.lonLeft * r);
          gl.uniform2f(U("uBand"), band[0], band[1]);
          gl.uniform3f(U("uSun"), Math.cos(sun.lat * r) * Math.cos(sun.lon * r), Math.cos(sun.lat * r) * Math.sin(sun.lon * r), Math.sin(sun.lat * r));
          // The cloud sheet slides west to east, once around in about twelve days.
          gl.uniform1f(U("uDrift"), -((date.getTime() / 864e5 / 12) % 1));
          gl.drawArrays(gl.TRIANGLES, 0, 3);
        },
      };
      return api;
    },
  };
})();
