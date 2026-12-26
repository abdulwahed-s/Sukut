// Drives a page and measures what Sukut plays. Loaded only by the automated tests, after filter.js.
// The test sound's voice tone climbs 100 Hz per second from 400 Hz, so its pitch shows which moment is heard.
(() => {
  const S = window.__sukut, wait = ms => new Promise(r => setTimeout(r, ms)), N = 4096, round = (x, n = 1) => +(+x).toFixed(n);
  let ears = null; const listen = () => { if (!S.master) return null; if (!ears || ears.context !== S.context) { ears = S.context.createAnalyser(); ears.fftSize = N; ears.smoothingTimeConstant = 0; S.master.connect(ears); } return ears; };
  const real = el => { let p = HTMLMediaElement.prototype; return S.items.get(el) ? S.reallyMuted(el) : null; };
  // One look: the strongest voice pitch, and how loud voice and music are.
  let late = 0; // some test files start their sound later than the picture, on purpose
  const look = el => { const a = listen(); if (!a) return { voice: -200, music: -200 }; const f = new Float32Array(N / 2); a.getFloatFrequencyData(f); const now = el ? el.currentTime : 0, bin = 48000 / N, top = (lo, hi) => { let m = Math.round(lo / bin); for (let i = m; i < hi / bin; i++) if (f[i] > f[m]) m = i; return m; }; const v = top(300, 2700), m = top(5800, 6200), x = f[v - 1], y = f[v], z = f[v + 1], hz = (v + 0.5 * (x - z) / (x - 2 * y + z)) * bin; return { voice: f[v], music: f[m], lag: ((hz - 400) / 100 + N / 96000 - now - (S.context.outputLatency || 0) + late) * 1000 }; };
  const measure = async (el, seconds) => {
    const lag = [], voice = [], gap = []; let quiet = 0, leak = 0, from = el ? el.currentTime : 0, loud = 0; const end = performance.now() + seconds * 1000, underruns = S.underruns, resyncs = S.resyncs, splices = S.splices, start = performance.now();
    while (performance.now() < end) { await wait(60); const r = look(el); if (el && !real(el)) leak++; if (r.voice > -60) { loud++; voice.push(r.voice); gap.push(r.voice - r.music); if (el) lag.push(r.lag); } else quiet++; }
    lag.sort((a, b) => a - b); gap.sort((a, b) => a - b); return { heard: round(loud / (loud + quiet), 2), voiceDb: round(voice.reduce((a, b) => a + b, 0) / (voice.length || 1)), removedDb: round(gap[gap.length >> 1] || 0), ...(el ? { lagMs: round(lag[lag.length >> 1] ?? NaN, 0), lagRange: [round(lag[lag.length >> 4] ?? NaN, 0), round(lag[lag.length - 1 - (lag.length >> 4)] ?? NaN, 0)], moved: round((el.currentTime - from) / (performance.now() - start) * 1000, 2), leak } : {}), underruns: S.underruns - underruns, resyncs: S.resyncs - resyncs, splices: S.splices - splices };
  };
  const until = async (test, ms) => { const start = performance.now(); while (performance.now() - start < ms) { if (test()) return round(performance.now() - start, 0); await wait(20); } return -1; };
  const player = () => { if (window.sound) return window.sound; const all = [...new Set([...document.querySelectorAll('video,audio'), ...S.items.keys()])].filter(e => e.currentSrc || e.src || e.srcObject); const shown = e => { const b = e.getBoundingClientRect(), x = b.x + b.width / 2, y = b.y + b.height / 2; return b.width > 0 && x > 0 && y > 0 && x < innerWidth && y < innerHeight; }; return all.sort((a, b) => (a.paused - b.paused) || (shown(b) - shown(a)) || (b.readyState - a.readyState) || (b.isConnected - a.isConnected))[0]; };
  window.__check = async kind => {
    late = { mixed: 0.0833, aac: 0.0232 }[kind] || 0;
    const R = { kind, api: ['ManagedMediaSource', 'MediaSource', 'AudioDecoder'].filter(n => window[n]).length }, T = {}; const step = async (n, f) => { try { R[n] = await f(); } catch (e) { R[n] = 'FAILED ' + (e && e.message || e); T[n] = false; } };
    if (kind === 'synth') { await wait(900); await step('synth', () => measure(null, 3)); const r = R.synth; T.filtered = r.removedDb > 30 && r.heard > 0.95; S.set(false); await wait(500); await step('off', async () => ({ ours: round(Math.max(-200, look(null).voice)) })); S.set(true); await wait(1200); await step('again', () => measure(null, 1)); T.off = R.off.ours < -60 && R.again.removedDb > 30; R.pass = T; R.errors = S.errors; return R; }
    await until(() => player(), 6000); const el = player(); if (!el) return { ...R, stopped: 'no player' };
    const good = (r, slack = 60) => r.removedDb > 30 && r.heard > 0.93 && Math.abs(r.lagMs) < slack && r.leak === 0 && r.underruns === 0 && r.splices === 0;
    await step('start', async () => { await el.play(); return until(() => look(el).voice > -60, 6000); }); T.start = R.start >= 0 && R.start < 2500; await wait(300);
    await step('play', () => measure(el, 4)); T.play = good(R.play);
    await step('jump', async () => { el.currentTime = 12; await until(() => !el.seeking, 4000); const back = await until(() => look(el).voice > -60 && Math.abs(look(el).lag) < 200, 4000); await wait(250); return { back, ...(await measure(el, 1.6)) }; }); T.jump = good(R.jump) && R.jump.back >= 0 && R.jump.back < 1200;
    await step('pause', async () => { el.pause(); await wait(350); const quiet = look(el).voice; const t = el.currentTime; await wait(300); await el.play(); await wait(500); return { quiet: round(Math.max(-200, quiet)), held: el.currentTime >= t, ...(await measure(el, 1.2)) }; }); T.pause = good(R.pause) && R.pause.quiet < -60;
    await step('faster', async () => { let r; for (let i = 0; i < 2 && !(r && r.moved > 1.3); i++) { el.currentTime = 3; await wait(300); el.playbackRate = 1.5; await wait(900); r = await measure(el, 2); el.playbackRate = 1; await wait(500); } return r; }); // twice, because a busy test Mac cannot always play faster
    T.faster = good(R.faster, 140) && Math.abs(R.faster.moved - 1.5) < 0.1;
    await step('mute', async () => { el.muted = true; await wait(350); const quiet = look(el).voice, says = el.muted; el.muted = false; await wait(350); const loud = look(el).voice; return { quiet: round(Math.max(-200, quiet)), says, loud: round(loud), saysAfter: el.muted }; }); T.mute = R.mute.quiet < -60 && R.mute.says === true && R.mute.loud > -60 && R.mute.saysAfter === false;
    await step('loop', async () => { el.loop = true; el.currentTime = Math.max(0, el.duration - 1); await until(() => !el.seeking && el.currentTime > 9, 4000); const again = await until(() => el.currentTime < 5, 6000), back = await until(() => look(el).voice > -60 && Math.abs(look(el).lag) < 200, 3000); await wait(250); const r = await measure(el, 1.2); el.loop = false; return { again, back, ...r }; }); T.loop = good(R.loop) && R.loop.again >= 0 && R.loop.back >= 0 && R.loop.back < 1200;
    await step('off', async () => { S.set(false); await wait(300); const r = { original: !S.reallyMuted(el), ours: round(Math.max(-200, look(el).voice)) }; S.set(true); await wait(200); r.muted = S.reallyMuted(el); await wait(1300); return { ...r, ...(await measure(el, 1)) }; }); T.off = R.off.original && R.off.ours < -60 && R.off.muted && good(R.off);
    el.pause(); R.pass = T; R.types = S.types.slice(0, 3); R.errors = S.errors; return R;
  };
  // Ads: which addresses loaded, what is visible, and whether a video site's ad description is gone.
  window.__ads = async (kind, answer) => {
    const shown = id => { const e = document.getElementById(id); return !!e && getComputedStyle(e).display !== 'none'; };
    if (kind === 'ads-video') { // a stand-in for YouTube's page, at YouTube's address
      const names = o => Object.keys(o || {}).join(), first = names(window.ytInitialPlayerResponse), parsed = names(JSON.parse(answer)), read = names(await new Response(answer).json()), clean = 'videoDetails';
      return { site: location.hostname, first, parsed, read, pass: { site: location.hostname === 'm.youtube.com', first: first === clean, parsed: parsed === clean, read: read === clean, hidden: !shown('promoted') && shown('normal') } };
    }
    await until(() => Object.keys(window.loaded || {}).length === 4, 8000); const l = window.loaded, block = kind === 'ads';
    return { loaded: l, pass: { ads: ['google', 'amazon', 'doubleclick'].every(n => l[n] === !block), normal: l.normal === true && shown('normal') && shown('shown'), hidden: shown('ad1') !== block && shown('div-gpt-ad-1') !== block } };
  };
})();
