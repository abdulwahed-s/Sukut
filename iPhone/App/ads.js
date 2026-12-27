// Sukut for iPhone: ads that come from the video site itself, so the list in ads.txt cannot block them.
// Runs before the page on sites where ad blocking is on. Sites change this often: an ad that gets through
// is not a fault in filtering, and its sound is filtered like any other.
(() => {
  'use strict';
  const on = name => location.hostname === name || location.hostname.endsWith('.' + name);
  const youtube = on('youtube.com') || on('youtube-nocookie.com'), feed = on('tiktok.com') || on('instagram.com');
  if (window.__sukutAds || !(youtube || feed)) return;
  const S = { removed: 0, skipped: 0 };
  Object.defineProperty(window, '__sukutAds', { value: S });

  // YouTube describes the ads next to the video. Without the description its player goes straight to the video.
  const PLAYER = ['adPlacements', 'playerAds', 'adSlots', 'adBreakHeartbeatParams'];
  const player = o => { for (const key of PLAYER) if (o[key] !== undefined) { delete o[key]; S.removed++; } };
  const without = (list, isAd) => { for (let i = list.length - 1; i >= 0; i--) if (isAd(list[i])) { list.splice(i, 1); S.removed++; } };
  const edges = o => { for (const part of Object.values(o)) if (part && Array.isArray(part.edges)) without(part.edges, e => !!(e && e.node && e.node.ad)); };
  const clean = o => {
    if (!o || typeof o !== 'object') return o;
    try {
      if (youtube) {
        for (const part of Array.isArray(o) ? o.slice(0, 8) : [o]) {
          if (!part || typeof part !== 'object') continue;
          player(part);
          if (part.playerResponse && typeof part.playerResponse === 'object') player(part.playerResponse);
          if (Array.isArray(part.entries)) without(part.entries, e => !!(e && e.command && e.command.reelWatchEndpoint && e.command.reelWatchEndpoint.adClientParams)); // Shorts
        }
      } else {
        if (Array.isArray(o.itemList)) without(o.itemList, e => !!(e && e.isAd)); // TikTok
        if (o.data && typeof o.data === 'object') edges(o.data); // Instagram
      }
    } catch { /* a frozen or unusual object stays as it is */ }
    return o;
  };
  const parse = JSON.parse;
  JSON.parse = function (...a) { return clean(parse.apply(this, a)); };
  const json = Response.prototype.json;
  Response.prototype.json = function () { return json.call(this).then(clean); };
  const answer = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, 'response');
  if (answer && answer.get) Object.defineProperty(XMLHttpRequest.prototype, 'response', { ...answer, get() { const r = answer.get.call(this); return this.responseType === 'json' ? clean(r) : r; } });
  if (!youtube) return;
  let first; // the first video's description is written into the page
  Object.defineProperty(window, 'ytInitialPlayerResponse', { configurable: true, get: () => first, set: value => { first = clean(value); } });

  // For an ad that still starts: press Skip, or go to its end.
  setInterval(() => {
    const box = document.querySelector('.html5-video-player.ad-showing');
    if (!box) return;
    const skip = box.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern'), video = box.querySelector('video');
    if (skip) { skip.click(); S.skipped++; } else if (video && video.duration > 0 && video.duration < 200 && video.currentTime < video.duration - 0.3) { video.currentTime = video.duration - 0.1; S.skipped++; }
  }, 400);
})();
