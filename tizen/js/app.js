'use strict';
/* AnimeWitcher Tizen TV client.
   Data: Firestore REST catalog + Algolia (recent/search) with live constants,
   same endpoints as the Flutter app. Playback: Samsung AVPlay.
   UI rule: DOM built once per screen; focus moves toggle classes and
   transform tracks only (no re-render, no scrollIntoView) -> no flicker. */

var PROJECT = 'animewitcher-1c66d';
var FS = 'https://firestore.googleapis.com/v1/projects/' + PROJECT +
         '/databases/(default)/documents';

function $(id) { return document.getElementById(id); }
function esc(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
    return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
  });
}
function setStatus(t) { $('status').textContent = t || ''; }
/* localStorage: continue-watching, favorites, preferred quality. */
function storeGet(key, fallback) {
  try { var v = localStorage.getItem(key); return v ? JSON.parse(v) : fallback; }
  catch (e) { return fallback; }
}
function storeSet(key, value) {
  try { localStorage.setItem(key, JSON.stringify(value)); } catch (e) {}
}
function getCW() { return storeGet('aw_cw', []); }
function getFavs() { return storeGet('aw_fav', []); }
function isFav(id) { return getFavs().some(function (f) { return String(f._id) === String(id); }); }
function toggleFav(item) {
  var favs = getFavs();
  var on = !isFav(item._id);
  if (!on) favs = favs.filter(function (f) { return String(f._id) !== String(item._id); });
  else favs.unshift({ _id: item._id, name: titleOf(item), poster_uri: posterOf(item),
                      cover_uri: backdropOf(item), type: item.type || '',
                      tags: item.tags || [], updatedAt: Date.now() });
  storeSet('aw_fav', favs.slice(0, 100));
  awTouch('fav', item._id, !on);
  awPushFav(item, on);
  return on;
}

function getLater() { return storeGet('aw_later', []); }
function isLater(id) { return getLater().some(function (f) { return String(f._id) === String(id); }); }
function toggleLater(item) {
  var list = getLater();
  var on = !isLater(item._id);
  if (!on) list = list.filter(function (f) { return String(f._id) !== String(item._id); });
  else list.unshift({ _id: item._id, name: titleOf(item), poster_uri: posterOf(item),
                      cover_uri: backdropOf(item), type: item.type || '', tags: item.tags || [],
                      updatedAt: Date.now() });
  storeSet('aw_later', list.slice(0, 100));
  awTouch('later', item._id, !on);
  awPushLater(item, on);
  return on;
}
/* Watched episodes: {animeId: [episodeId,...]} */
function getWatched() { return storeGet('aw_watched', {}); }
function isWatched(animeId, epId) {
  var w = getWatched()[String(animeId)] || [];
  return w.some(function (x) { return String(x) === String(epId); });
}
function markWatched(animeId, epId, on) {
  var all = getWatched(), key = String(animeId);
  var list = all[key] || [];
  var had = list.some(function (x) { return String(x) === String(epId); });
  if (on && !had) {
    list.push(epId);
    var st = getStats(); st.episodes = (st.episodes || 0) + 1; storeSet('aw_stats', st);
  } else if (!on && had) {
    list = list.filter(function (x) { return String(x) !== String(epId); });
  }
  all[key] = list;
  storeSet('aw_watched', all);
  if ((on && !had) || (!on && had)) {
    awTouch('watched', animeId, false);
    awPushWatched(animeId, epId, on);
  }
  return on;
}
function getStats() { return storeGet('aw_stats', { seconds: 0, episodes: 0, genres: {} }); }
function setting(key, fallback) {
  var v = storeGet('aw_set_' + key, null);
  return v === null ? fallback : v;
}
function setSetting(key, value) { storeSet('aw_set_' + key, value); }
/* Color themes: accent variable swap, persisted. */
var THEMES = [
  { id: 'yellow', label: 'أصفر', accent: '#ffd400', ink: '#111' },
  { id: 'red', label: 'أحمر', accent: '#e50914', ink: '#fff' },
  { id: 'blue', label: 'أزرق', accent: '#2f7bff', ink: '#fff' },
  { id: 'purple', label: 'بنفسجي', accent: '#9b5cff', ink: '#fff' }
];
function applyTheme() {
  var id = setting('theme', 'yellow');
  var t = THEMES.filter(function (x) { return x.id === id; })[0] || THEMES[0];
  try {
    document.documentElement.style.setProperty('--accent', t.accent);
    document.documentElement.style.setProperty('--accent-ink', t.ink);
  } catch (e) {}
  return t;
}
function dataSaver() { return !!setting('datasaver', false); }
/* MAL CDN serves resized posters at /r/<w>x<h>/ (verified live:
   100x140 = 5.6KB vs 56KB medium). Other hosts pass through. */
function smallPoster(url) {
  if (!url) return url;
  var m = url.match(/^(https:\/\/cdn\.myanimelist\.net)\/images\/(.+)$/);
  if (m) return m[1] + '/r/100x140/images/' + m[2].replace(/l(\.(?:jpg|webp|png))$/, '$1');
  return url;
}
/* Kids lock: simple hash only (not real security, just a child barrier). */
function pinHash(pin) {
  var h = 5381, str = 'aw-kids:' + pin;
  for (var i = 0; i < str.length; i++) h = ((h << 5) + h + str.charCodeAt(i)) | 0;
  return String(h);
}
function getKids() { return storeGet('aw_kids', { pin: '', genres: [] }); }
var kidsUnlocked = false;
function lockedGenres() {
  var k = getKids();
  return (k.pin && !kidsUnlocked) ? (k.genres || []) : [];
}
function itemLocked(item) {
  var locked = lockedGenres();
  if (!locked.length) return false;
  var tags = item.tags || [];
  return tags.some(function (t) { return locked.indexOf(t) !== -1; });
}
/* Navigation click: generated, no audio file. */
var audioCtx = null;
function navClick() {
  if (!setting('sound', true)) return;
  try {
    if (!audioCtx) audioCtx = new (window.AudioContext || window.webkitAudioContext)();
    if (audioCtx.state === 'suspended') audioCtx.resume();
    var osc = audioCtx.createOscillator(), gain = audioCtx.createGain();
    osc.type = 'sine';
    osc.frequency.setValueAtTime(840, audioCtx.currentTime);
    osc.frequency.exponentialRampToValueAtTime(620, audioCtx.currentTime + 0.045);
    gain.gain.setValueAtTime(0.035, audioCtx.currentTime);
    gain.gain.exponentialRampToValueAtTime(0.0001, audioCtx.currentTime + 0.05);
    osc.connect(gain); gain.connect(audioCtx.destination);
    osc.start(); osc.stop(audioCtx.currentTime + 0.055);
  } catch (e) {}
}
/* Toast (new-episode notice). ENTER/BACK dismisses without other action. */
var toastTimer = null;
function showToast(text) {
  var el = $('toast');
  el.textContent = text;
  el.classList.remove('hidden');
  el.style.opacity = '1';
  clearTimeout(toastTimer);
  toastTimer = setTimeout(hideToast, 9000);
}
function hideToast() {
  var el = $('toast');
  el.style.opacity = '0';
  setTimeout(function () { el.classList.add('hidden'); }, 320);
}
function toastVisible() { return !$('toast').classList.contains('hidden'); }
function serverFamily(name) {
  var n = String(name || '').toUpperCase();
  if (n.indexOf('MF') === 0 || n.indexOf('MEDIAFIRE') !== -1) return 'MF';
  if (n.indexOf('PD') === 0 || n.indexOf('PIXEL') !== -1) return 'PD';
  if (n.indexOf('GF') === 0 || n.indexOf('GOFILE') !== -1) return 'GF';
  if (n.indexOf('ST') === 0 || n.indexOf('STREAMTAPE') !== -1) return 'ST';
  return n.replace(/[^A-Z]/g, '').slice(0, 4);
}
function savePref(server) {
  storeSet('aw_pref', { quality: server.quality || '', family: serverFamily(server.name) });
}
function qualityNum(q) {
  var m = String(q || '').match(/(\d{3,4})/);
  return m ? parseInt(m[1], 10) : 9999;
}
function prefIndex(list) {
  var pref = storeGet('aw_pref', null);
  if (!list.length) return 0;
  if (dataSaver()) {
    /* Lowest quality wins; preferred family breaks ties. */
    var best = 0;
    for (var j = 1; j < list.length; j++) {
      var qj = qualityNum(list[j].quality), qb = qualityNum(list[best].quality);
      if (qj < qb || (qj === qb && pref &&
          serverFamily(list[j].name) === pref.family &&
          serverFamily(list[best].name) !== pref.family)) best = j;
    }
    return best;
  }
  if (!pref) return 0;
  var i;
  for (i = 0; i < list.length; i++)
    if (serverFamily(list[i].name) === pref.family && list[i].quality === pref.quality) return i;
  for (i = 0; i < list.length; i++) if (list[i].quality === pref.quality) return i;
  for (i = 0; i < list.length; i++) if (serverFamily(list[i].name) === pref.family) return i;
  return 0;
}
function fetchJson(url, opts) {
  return fetch(url, opts || {}).then(function (r) {
    if (!r.ok) throw new Error('HTTP ' + r.status);
    return r.json();
  });
}
function fsValue(v) {
  if (!v || typeof v !== 'object') return null;
  if ('stringValue' in v) return v.stringValue;
  if ('integerValue' in v) return parseInt(v.integerValue, 10);
  if ('doubleValue' in v) return v.doubleValue;
  if ('booleanValue' in v) return v.booleanValue;
  if ('nullValue' in v) return null;
  if ('timestampValue' in v) return v.timestampValue;
  if ('arrayValue' in v) return (v.arrayValue.values || []).map(fsValue);
  if ('mapValue' in v) return fsFields(v.mapValue.fields);
  return null;
}
function fsFields(fields) {
  var out = {};
  if (!fields) return out;
  Object.keys(fields).forEach(function (k) { out[k] = fsValue(fields[k]); });
  return out;
}
function docHit(doc) {
  if (!doc) return null;
  var hit = fsFields(doc.fields);
  hit._id = (doc.name || '').split('/').pop();
  return hit;
}
function runQuery(structuredQuery, parent) {
  var url = parent ? FS + '/' + parent + ':runQuery' : FS + ':runQuery';
  return fetchJson(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ structuredQuery: structuredQuery })
  }).then(function (rows) {
    return rows.filter(function (r) { return r.document; })
               .map(function (r) { return docHit(r.document); });
  });
}
function getDoc(path) { return fetchJson(FS + '/' + path).then(docHit); }

function posterOf(hit) {
  if (!hit) return '';
  var p = hit.poster || {};
  var url = hit.poster_uri || p.medium || p.large || hit.cover_uri || '';
  return dataSaver() ? smallPoster(url) : url;
}
function backdropOf(hit) {
  if (!hit) return '';
  var p = hit.poster || {};
  if (dataSaver()) {
    /* Skip heavy cover art; small poster stretched by CSS instead. */
    return smallPoster(p.medium || hit.poster_uri || p.large || '');
  }
  return hit.cover_uri || p.large || hit.poster_uri || p.medium || '';
}
function titleOf(hit) { return hit.name || hit.english_title || hit._id || ''; }
/* Clean meta only: rating / year / known type / known status.
   Raw catalog values like type=«اونا» (ONA) must not show alone under
   the hero title; type/status appear only beside rating or year. */
var TYPE_LABELS = { 'فيلم': 'فيلم', 'فلم': 'فيلم', 'مسلسل': 'مسلسل',
  'اونا': 'ONA', 'أونا': 'ONA', 'ona': 'ONA',
  'اوفا': 'OVA', 'أوفا': 'OVA', 'ova': 'OVA', 'خاصة': 'خاصة' };
var STATE_LABELS = { 'مستمر': 'مستمر', 'مكتمل': 'مكتمل' };
function subOf(hit) {
  var d = hit.details || {};
  var head = [];
  var rating = parseFloat(d.mal_mean || d.mal_score);
  if (rating > 0) head.push('★ ' + rating.toFixed(1));
  var year = String(d.year || hit.year || '').match(/(19|20)\d\d/);
  if (year) head.push(year[0]);
  if (!head.length) return '';  /* lone type/status reads as stray text */
  var type = TYPE_LABELS[String(hit.type || d.type || '').trim().toLowerCase()];
  if (type) head.push(type);
  var state = STATE_LABELS[String(d.state || d.status || '').trim()];
  if (state) head.push(state);
  return head.join('  •  ');
}

/* Algolia credentials come live from Settings/constants (never hardcoded),
   cached after first read; same flow as Flutter _refreshRemoteConstants. */
var algoliaCreds = null;
function getAlgoliaCreds() {
  if (algoliaCreds) return Promise.resolve(algoliaCreds);
  return getDoc('Settings/constants').then(function (doc) {
    var ss = (doc && doc.search_settings) || {};
    algoliaCreds = {
      appId: ss.app_id_v3 || ss.app_id || '',
      apiKey: ss.api_key || ss.search_api_key || '',
      active: ss.is_search_active !== false
    };
    return algoliaCreds;
  });
}
function algoliaQuery(index, params) {
  return getAlgoliaCreds().then(function (c) {
    if (!c.appId || !c.apiKey || !c.active) return [];
    return fetchJson('https://' + c.appId + '-dsn.algolia.net/1/indexes/' +
                     index + '/query', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json',
                 'X-Algolia-Application-Id': c.appId,
                 'X-Algolia-API-Key': c.apiKey },
      body: JSON.stringify({ params: params })
    }).then(function (res) { return res.hits || []; });
  });
}

/* ---------- views ---------- */
var view = 'home';
function show(name) {
  view = name;
  ['home', 'search', 'details', 'servers', 'player', 'grid', 'stats'].forEach(function (v) {
    $('view-' + v).classList.toggle('hidden', v !== name);
  });
  $('topbar').style.display = name === 'player' ? 'none' : '';
  resetIdle();
}

/* Posters: eager for first screenful, lazy after; fade in once loaded,
   then stay in DOM forever (never re-created on focus moves). */
var posterObserver = ('IntersectionObserver' in window)
  ? new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (e.isIntersecting) {
          loadImg(e.target, e.target.getAttribute('data-src'));
          posterObserver.unobserve(e.target);
        }
      });
    }, { rootMargin: '900px' })
  : null;
function loadImg(img, url) {
  if (!url) return;
  img.onload = function () { img.classList.add('loaded'); };
  img.src = url;
}
function posterImg(url, eager) {
  var img = document.createElement('img');
  img.alt = '';
  if (url && (eager || !posterObserver)) loadImg(img, url);
  else if (url) { img.setAttribute('data-src', url); posterObserver.observe(img); }
  return img;
}
function makeCard(item, eager) {
  var card = document.createElement('div');
  if (item._viewAll) {
    card.className = 'card viewall';
    var vb = document.createElement('div');
    vb.className = 'poster';
    vb.textContent = 'عرض الكل';
    var vr = document.createElement('div');
    vr.className = 'ring';
    vb.appendChild(vr);
    card.appendChild(vb);
    var vt = document.createElement('div');
    vt.className = 't';
    card.appendChild(vt);
    return card;
  }
  card.className = 'card';
  var box = document.createElement('div');
  box.className = 'poster';
  box.appendChild(posterImg(posterOf(item), eager));
  var ring = document.createElement('div');
  ring.className = 'ring';
  box.appendChild(ring);
  if (item._progress > 0) {
    var prog = document.createElement('div');
    prog.className = 'prog';
    var fill = document.createElement('i');
    fill.style.width = Math.min(100, item._progress * 100) + '%';
    prog.appendChild(fill);
    box.appendChild(prog);
  }
  card.appendChild(box);
  var t = document.createElement('div');
  t.className = 't';
  t.textContent = titleOf(item);
  card.appendChild(t);
  if (item._epName) {
    var s = document.createElement('div');
    s.className = 's';
    s.textContent = item._epName;
    card.appendChild(s);
  }
  return card;
}

/* ---------- home ---------- */
var CARD_STEP = 216;   /* 196 card + 20 gap */
var ROW_H = 492;   /* must match .row height in app.css */
var homeRows = [];     /* [{title, items, trackEl, cardEls, col}] */
var focus = { row: 0, zone: 'rows' };  /* zone: rows | top */
var TOP_BTNS = ['search-btn', 'random-btn', 'stats-btn'];
var topFocus = 0;
var heroTimer = null, heroFront = 'a', heroUrl = '';

function catalogQuery(offset, limit) {
  return runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details', 'tags']
      .map(function (f) { return { fieldPath: f }; }) },
    orderBy: [{ field: { fieldPath: 'details.mal_rank' }, direction: 'ASCENDING' }],
    offset: offset, limit: limit
  });
}
function moviesQuery(limit) {
  return runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details', 'tags']
      .map(function (f) { return { fieldPath: f }; }) },
    where: { fieldFilter: { field: { fieldPath: 'type' }, op: 'EQUAL',
             value: { stringValue: 'فيلم' } } },
    orderBy: [{ field: { fieldPath: 'details.mal_rank' }, direction: 'ASCENDING' }],
    limit: limit
  });
}
function latestEpisodesQuery(limit) {
  return algoliaQuery('recent', 'query=&hitsPerPage=' + limit +
                      '&page=0&attributesToHighlight=[]')
    .then(function (hits) {
      return hits.map(function (h) {
        return {
          _id: h.anime_id || h.name || '',
          name: h.name || h.title || '',
          poster_uri: h.poster_uri || h.poster_url_aniList || '',
          cover_uri: h.cover_uri || '',
          poster: h.poster || {},
          type: h.type || '',
          _epId: h.episode_id || '',
          _epName: h.episode_name ||
            (h.episode_number != null ? 'الحلقة ' + h.episode_number : '')
        };
      }).filter(function (i) { return i._id && passesFilters(i); }).slice(0, 40);
    });
}
function genreQuery(tag, limit) {
  /* Algolia series index is rank-ordered and filters by tag (verified
     live); Firestore rules reject the old limit:100 query with 403,
     which silently emptied genre rows. */
  return algoliaQuery('series',
    'query=&hitsPerPage=' + limit + '&page=0&attributesToHighlight=[]' +
    '&filters=' + encodeURIComponent('tags:"' + tag + '"') +
    '&attributesToRetrieve=' + encodeURIComponent(
      '["name","english_title","poster_uri","cover_uri","poster","type","details","tags"]'))
    .then(function (hits) {
      return hits.map(function (h) {
        h._id = h.objectID || h._id || '';
        return h;
      }).filter(function (i) { return i._id && !itemLocked(i); });
    });
}
var WEEKDAYS_AR = ['الأحد', 'الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
function airingTodayQuery() {
  /* Catalog carries show_time = Arabic weekday for ongoing anime
     (verified live in Firestore + Algolia). Rules reject limit>24
     and composite show_time+state, so filter/sort locally. */
  var day = WEEKDAYS_AR[new Date().getDay()];
  return runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details', 'tags', 'show_time']
      .map(function (f) { return { fieldPath: f }; }) },
    where: { fieldFilter: { field: { fieldPath: 'show_time' }, op: 'EQUAL',
             value: { stringValue: day } } },
    limit: 24
  }).then(function (items) {
    return items.filter(function (i) {
      var st = i.details && i.details.state;
      return (!st || st === 'مستمر') && !itemLocked(i);
    }).sort(function (a, b) {
      return ((a.details && a.details.mal_rank) || 99999) -
             ((b.details && b.details.mal_rank) || 99999);
    }).map(function (i) { i._epName = 'يعرض اليوم • ' + day; return i; });
  });
}
function cwRowItems() {
  return getCW().map(function (e) {
    return { _id: e.animeId, name: e.title, poster_uri: e.poster, cover_uri: e.cover || '',
             _epId: e.episodeId, _epName: e.episodeName, _resumeAt: e.position,
             _progress: e.duration ? e.position / e.duration : 0 };
  });
}
function orEmpty(p) { return p.catch(function () { return []; }); }
function hideSplash() {
  var sp = $('splash');
  if (sp && !sp.classList.contains('gone')) {
    sp.classList.add('gone');
    setTimeout(function () { sp.style.display = 'none'; }, 600);
  }
}
function loadHome() {
  show('home');
  $('home-loading').classList.remove('hidden');
  Promise.all([orEmpty(latestEpisodesQuery(24)), catalogQuery(0, 24),
               orEmpty(moviesQuery(24)), catalogQuery(24, 24),
               orEmpty(genreQuery('اكشن', 24)), orEmpty(genreQuery('كوميدي', 24)),
               orEmpty(genreQuery('دراما', 24)), orEmpty(genreQuery('مغامرات', 24)),
               orEmpty(airingTodayQuery())])
    .then(function (res) {
      homeRows = [
        { title: 'استكمل المشاهدة', items: cwRowItems(), kind: 'cw' },
        { title: 'المفضلة', items: getFavs(), kind: 'fav' },
        { title: 'المشاهدة لاحقًا', items: getLater(), kind: 'later' },
        { title: 'بينزل النهاردة', items: res[8], viewAll: true },
        { title: 'آخر الحلقات', items: res[0], viewAll: true },
        { title: 'الأعلى تقييمًا', items: res[1], viewAll: true },
        { title: 'أفلام', items: res[2], viewAll: true },
        { title: 'أكشن', genre: 'أكشن', items: res[4], viewAll: true },
        { title: 'كوميدي', genre: 'كوميدي', items: res[5], viewAll: true },
        { title: 'دراما', genre: 'دراما', items: res[6], viewAll: true },
        { title: 'مغامرات', genre: 'مغامرات', items: res[7], viewAll: true },
        { title: 'المزيد من الأعلى تقييمًا', items: res[3], viewAll: true }
      ].filter(function (r) {
          if (r.genre && lockedGenres().indexOf(r.genre) !== -1) return false;
          return r.items.length;
        })
       .map(function (r) {
         r.col = 0;
         if (r.viewAll) r.items = r.items.concat([{ _viewAll: true, _rowTitle: r.title }]);
         return r;
       });
      $('home-loading').classList.add('hidden');
      buildHome();
      hideSplash();
      checkNewEpisodes(res[0]);
    })
    .catch(function (e) {
      $('home-loading').textContent = 'تعذر تحميل الكتالوج: ' + e.message;
      hideSplash();
    });
}
/* Build row DOM once. Focus movement never touches innerHTML again. */
function buildHome() {
  var wrap = $('rows');
  wrap.innerHTML = '';
  homeRows.forEach(function (row, ri) {
    var rowEl = document.createElement('div');
    rowEl.className = 'row';
    var title = document.createElement('div');
    title.className = 'row-title';
    title.textContent = row.title;
    rowEl.appendChild(title);
    var track = document.createElement('div');
    track.className = 'row-track';
    row.cardEls = row.items.map(function (item, ci) {
      var card = makeCard(item, ri < 2 && ci < 9);
      track.appendChild(card);
      return card;
    });
    row.trackEl = track;
    row.rowEl = rowEl;
    rowEl.appendChild(track);
    wrap.appendChild(rowEl);
  });
  focus = { row: 0, zone: 'rows' };
  applyHomeFocus(true);
}
function focusedItem() {
  var row = homeRows[focus.row];
  return row ? row.items[row.col] : null;
}
/* Move focus visuals only: two class toggles + track/rows transforms. */
function applyHomeFocus(instant) {
  homeRows.forEach(function (row, ri) {
    row.rowEl.classList.toggle('active', ri === focus.row && focus.zone === 'rows');
    row.cardEls.forEach(function (el, ci) {
      el.classList.toggle('focused',
        focus.zone === 'rows' && ri === focus.row && ci === row.col);
    });
    /* RTL track overflows to the left; shift right to reveal focused card,
       keeping it 2 cards from the right edge once past the start. */
    var shift = Math.max(0, row.col - 2) * CARD_STEP;
    row.trackEl.style.transform = 'translate3d(' + shift + 'px,0,0)';
  });
  $('rows').style.transform =
    'translate3d(0,' + (-focus.row * ROW_H) + 'px,0)';
  TOP_BTNS.forEach(function (id, i) {
    $(id).classList.toggle('focused', focus.zone === 'top' && i === topFocus);
  });
  scheduleHero(instant);
}
function scheduleHero(instant) {
  clearTimeout(heroTimer);
  heroTimer = setTimeout(updateHero, instant ? 0 : 260);
}
function updateHero() {
  var item = focusedItem();
  if (!item) return;
  if (item._viewAll) {
    $('hero-title').textContent = item._rowTitle || '';
    $('hero-meta').textContent = '';
    $('hero-ep').textContent = 'عرض الكل';
    return;
  }
  $('hero-title').textContent = titleOf(item);
  $('hero-meta').textContent = subOf(item);
  $('hero-ep').textContent = item._epName ? 'أحدث حلقة: ' + item._epName : '';
  var url = backdropOf(item);
  if (!url || url === heroUrl) return;
  heroUrl = url;
  /* Preload + decode off-screen, then crossfade opacity between layers. */
  var pre = new Image();
  pre.onload = function () {
    if (heroUrl !== url) return;  /* focus moved on */
    var back = heroFront === 'a' ? 'b' : 'a';
    var backEl = $('hero-img-' + back), frontEl = $('hero-img-' + heroFront);
    backEl.src = url;
    backEl.classList.add('on');
    frontEl.classList.remove('on');
    heroFront = back;
  };
  pre.src = url;
}
function moveHome(dx, dy) {
  if (!homeRows.length) return;
  if (focus.zone === 'top') {
    if (dy > 0) { focus.zone = 'rows'; }
    else if (dx) {  /* TOP_BTNS index grows visually right; dx>0 = Left */
      topFocus = Math.max(0, Math.min(TOP_BTNS.length - 1, topFocus - dx));
    }
    applyHomeFocus();
    return;
  }
  if (dy < 0 && focus.row === 0) { focus.zone = 'top'; applyHomeFocus(); return; }
  focus.row = Math.max(0, Math.min(homeRows.length - 1, focus.row + dy));
  var row = homeRows[focus.row];
  row.col = Math.max(0, Math.min(row.items.length - 1, row.col + dx));
  applyHomeFocus();
}


function openRandom() {
  setStatus('جارٍ اختيار أنمي عشوائي…');
  var offset = Math.floor(Math.random() * 240);
  catalogQuery(offset, 24).then(function (items) {
    items = items.filter(function (i) { return !itemLocked(i); });
    if (!items.length) return catalogQuery(0, 24);
    return items;
  }).then(function (items) {
    setStatus('');
    if (items && items.length) {
      searchReturn = false;
      openDetails(items[Math.floor(Math.random() * items.length)]);
    }
  }).catch(function () { setStatus('تعذر اختيار أنمي عشوائي'); });
}
/* New-episode notice for favorites, compared against last seen state. */
function checkNewEpisodes(recent) {
  var favs = getFavs();
  if (!favs.length || !recent || !recent.length) return;
  var seen = storeGet('aw_seen_fav', {});
  var firstRun = !Object.keys(seen).length;
  var notices = [];
  favs.forEach(function (f) {
    var hit = null;
    recent.forEach(function (r) {
      if (String(r._id) === String(f._id) && !hit) hit = r;
    });
    if (!hit || !hit._epName) return;
    if (!firstRun && seen[f._id] && seen[f._id] !== hit._epName)
      notices.push(titleOf(f) + ' — ' + hit._epName);
    seen[f._id] = hit._epName;
  });
  storeSet('aw_seen_fav', seen);
  if (notices.length)
    showToast('🔔 حلقة جديدة: ' + notices.join('  •  ') + '   (OK للإغلاق)');
}
/* ---------- view-all grid ---------- */
var grid = { title: '', items: [], focus: 0, cardEls: [] };
var GRID_COLS = 8;
function openGrid(row) {
  grid.title = row.title;
  grid.items = row.items.filter(function (i) { return !i._viewAll; });
  grid.focus = Math.min(row.col, grid.items.length - 1);
  show('grid');
  $('grid-title').textContent = row.title;
  var wrap = $('grid');
  wrap.innerHTML = '';
  grid.cardEls = grid.items.map(function (item, i) {
    var card = makeCard(item, i < 16);
    wrap.appendChild(card);
    return card;
  });
  applyGridFocus();
}
function applyGridFocus() {
  grid.cardEls.forEach(function (el, i) {
    el.classList.toggle('focused', i === grid.focus);
  });
  var row = Math.floor(grid.focus / GRID_COLS);
  $('grid').style.transform =
    'translate3d(0,' + (-Math.max(0, row - 1) * 374) + 'px,0)';
}
function moveGrid(dx, dy) {
  if (!grid.items.length) return;
  grid.focus = Math.max(0, Math.min(grid.items.length - 1,
    grid.focus + dx + dy * GRID_COLS));
  applyGridFocus();
}

/* ---------- search ---------- */
var KB_AR = ['ابتثجحخدذر', 'زسشصضطظعغف', 'قكلمنهويةؤئ', 'ءآأإلألإلآة'];
var KB_EN = ['1234567890', 'qwertyuiop', 'asdfghjkl', 'zxcvbnm'];
var search = { query: '', lang: 'ar', zone: 'kb', kbRow: 0, kbCol: 0,
               items: [], focus: 0, timer: null, seq: 0,
               filters: { year: 'الكل', type: 'الكل', state: 'الكل' }, filterFocus: 0 };
var FILTER_DEFS = [
  { key: 'year', label: 'السنة', values: ['الكل', '2026', '2025', '2024', '2023', '2022', '2021', '2020', 'قبل 2020'] },
  { key: 'type', label: 'النوع', values: ['الكل', 'مسلسل', 'فيلم', 'اونا', 'اوفا'] },
  { key: 'state', label: 'الحالة', values: ['الكل', 'مستمر', 'مكتمل'] }
];
function buildFilters() {
  var wrap = $('search-filters');
  wrap.innerHTML = '';
  search.filterEls = FILTER_DEFS.map(function (def, i) {
    var el = document.createElement('div');
    el.className = 'chip';
    el.textContent = def.label + ': ' + search.filters[def.key];
    wrap.appendChild(el);
    return el;
  });
}
function cycleFilter() {
  var def = FILTER_DEFS[search.filterFocus];
  var idx = def.values.indexOf(search.filters[def.key]);
  search.filters[def.key] = def.values[(idx + 1) % def.values.length];
  buildFilters();
  applySearchFocus();
  runSearch(false);
}
function passesFilters(h) {
  var f = search.filters, d = h.details || {};
  if (itemLocked(h)) return false;
  if (f.type !== 'الكل' && String(h.type || '').trim() !== f.type) return false;
  if (f.state !== 'الكل' && String(d.state || '').trim() !== f.state) return false;
  if (f.year !== 'الكل') {
    var y = parseInt(String(d.year || '').match(/(19|20)\d\d/), 10);
    if (!y) return false;
    if (f.year === 'قبل 2020') { if (y >= 2020) return false; }
    else if (y !== parseInt(f.year, 10)) return false;
  }
  return true;
}
var SEARCH_COLS = 5;
function getSearchHistory() { return storeGet('aw_search_hist', []); }
function saveSearchHistory(q) {
  q = String(q || '').trim();
  if (q.length < 2) return;
  var list = getSearchHistory().filter(function (x) { return x !== q; });
  list.unshift(q);
  storeSet('aw_search_hist', list.slice(0, 10));
}
function buildSearchHistory() {
  var wrap = $('search-history');
  var list = getSearchHistory();
  var showHist = !search.query.trim() && list.length;
  wrap.classList.toggle('hidden', !showHist);
  wrap.innerHTML = '';
  search.histEls = [];
  if (!showHist) return;
  var label = document.createElement('div');
  label.className = 'hist-label';
  label.textContent = 'عمليات بحث سابقة:';
  wrap.appendChild(label);
  search.histItems = list.concat(['مسح الكل']);
  search.histFocus = Math.max(0, Math.min(search.histItems.length - 1, search.histFocus || 0));
  search.histEls = search.histItems.map(function (q) {
    var el = document.createElement('div');
    el.className = 'hist-chip';
    el.textContent = q;
    wrap.appendChild(el);
    return el;
  });
}
function historyVisible() {
  return !$('search-history').classList.contains('hidden');
}
function deleteHistoryAt(i) {
  var list = getSearchHistory();
  if (i >= list.length) return;
  list.splice(i, 1);
  storeSet('aw_search_hist', list);
  buildSearchHistory();
  if (!historyVisible() && search.zone === 'history') search.zone = 'kb';
  applySearchFocus();
}

function kbRows() {
  var letters = (search.lang === 'ar' ? KB_AR : KB_EN).map(function (r) {
    return r.split('');
  });
  var last = ['مسافة', 'حذف', 'مسح', search.lang === 'ar' ? 'EN' : 'عربي', 'بحث'];
  if (voiceAvailable()) last.push('بحث صوتي');
  letters.push(last);
  return letters;
}
function openSearch() {
  show('search');
  search.zone = 'kb'; search.kbRow = 0; search.kbCol = 0;
  buildKeyboard();
  buildFilters();
  buildSearchHistory();
  applySearchFocus();
}
function buildKeyboard() {
  var wrap = $('keyboard');
  /* Arabic keys read right-to-left; English keys left-to-right. */
  wrap.style.direction = search.lang === 'ar' ? 'rtl' : 'ltr';
  wrap.innerHTML = '';
  search.keyEls = kbRows().map(function (row) {
    var rowEl = document.createElement('div');
    rowEl.className = 'kb-row';
    var els = row.map(function (k) {
      var el = document.createElement('div');
      el.className = 'key' + (k.length > 1 ? ' wide' : '');
      el.textContent = k;
      rowEl.appendChild(el);
      return el;
    });
    wrap.appendChild(rowEl);
    return els;
  });
}
function applySearchFocus() {
  var rows = kbRows();
  search.kbRow = Math.max(0, Math.min(rows.length - 1, search.kbRow));
  search.kbCol = Math.max(0, Math.min(rows[search.kbRow].length - 1, search.kbCol));
  search.keyEls.forEach(function (rowEls, ri) {
    rowEls.forEach(function (el, ci) {
      el.classList.toggle('focused',
        search.zone === 'kb' && ri === search.kbRow && ci === search.kbCol);
    });
  });
  if (search.cardEls) {
    search.cardEls.forEach(function (el, i) {
      el.classList.toggle('focused', search.zone === 'results' && i === search.focus);
    });
    var gridRow = Math.floor(search.focus / SEARCH_COLS);
    $('search-grid').style.transform =
      'translate3d(0,' + (-Math.max(0, gridRow - 1) * 374) + 'px,0)';
  }
  if (search.filterEls) search.filterEls.forEach(function (el, i) {
    el.classList.toggle('focused', search.zone === 'filters' && i === search.filterFocus);
  });
  if (search.histEls) {
    search.histEls.forEach(function (el, i) {
      el.classList.toggle('focused', search.zone === 'history' && i === search.histFocus);
    });
    var histShift = Math.max(0, (search.histFocus || 0) - 3) * 260;
    $('search-history').style.transform = 'translate3d(' + histShift + 'px,0,0)';
  }
  $('search-query').textContent = search.query;
  $('search-placeholder').style.display = search.query ? 'none' : '';
}
/* Voice search: only when the TV exposes an API; hidden otherwise.
   Untestable off-device, everything guarded. */
function voiceAvailable() {
  return !!(window.SpeechRecognition || window.webkitSpeechRecognition ||
            (window.tizen && tizen.voicecontrol));
}
function startVoiceSearch() {
  $('search-msg').textContent = 'استمع الآن… تحدث باسم الأنمي';
  var SR = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (SR) {
    try {
      var rec = new SR();
      rec.lang = 'ar-EG';
      rec.interimResults = false;
      rec.maxAlternatives = 1;
      rec.onresult = function (ev) {
        var text = ev.results && ev.results[0] && ev.results[0][0] &&
                   ev.results[0][0].transcript;
        if (text) {
          search.query = text.trim();
          applySearchFocus();
          runSearch(true);
        }
      };
      rec.onerror = function () {
        $('search-msg').textContent = 'تعذر البحث الصوتي، اكتب باللوحة';
      };
      rec.start();
      return;
    } catch (e) { /* fall through */ }
  }
  if (window.tizen && tizen.voicecontrol) {
    try {
      tizen.voicecontrol.getVoiceControlClient().start(function () {});
      $('search-msg').textContent = 'البحث الصوتي غير متاح على هذا التلفاز بعد';
      return;
    } catch (e) { /* fall through */ }
  }
  $('search-msg').textContent = 'البحث الصوتي غير متاح على هذا التلفاز';
}
function pressKey(k) {
  if (k === 'بحث صوتي') { startVoiceSearch(); return; }
  if (k === 'مسافة') search.query += ' ';
  else if (k === 'حذف') search.query = search.query.slice(0, -1);
  else if (k === 'مسح') search.query = '';
  else if (k === 'EN' || k === 'عربي') {
    search.lang = search.lang === 'ar' ? 'en' : 'ar';
    buildKeyboard();
  } else if (k === 'بحث') { runSearch(true); return; }
  else search.query += k;
  buildSearchHistory();
  applySearchFocus();
  clearTimeout(search.timer);
  search.timer = setTimeout(function () { runSearch(false); }, 450);
}
function runSearch(jumpToResults) {
  var q = search.query.trim();
  if (jumpToResults && q) saveSearchHistory(q);
  var seq = ++search.seq;
  if (!q) {
    search.items = []; search.cardEls = [];
    $('search-grid').innerHTML = '';
    $('search-msg').textContent = 'اكتب اسم الأنمي';
    buildSearchHistory();
    applySearchFocus();
    return;
  }
  $('search-msg').textContent = 'جارٍ البحث…';
  algoliaQuery('series',
    'query=' + encodeURIComponent(q) + '&hitsPerPage=100&page=0' +
    '&attributesToHighlight=[]' +
    '&attributesToRetrieve=' + encodeURIComponent(
      '["name","english_title","poster_uri","cover_uri","poster","type","details","story","tags"]'))
    .then(function (hits) {
      if (seq !== search.seq) return;  /* stale response */
      search.items = hits.map(function (h) {
        h._id = h.objectID || h._id || '';
        return h;
      }).filter(function (i) { return i._id && passesFilters(i); }).slice(0, 40);
      search.focus = 0;
      var grid = $('search-grid');
      grid.innerHTML = '';
      search.cardEls = search.items.map(function (item, i) {
        var card = makeCard(item, i < 10);
        grid.appendChild(card);
        return card;
      });
      $('search-msg').textContent = search.items.length
        ? search.items.length + ' نتيجة — الأسهم للتنقل، OK للفتح'
        : 'لا توجد نتائج';
      if (jumpToResults && search.items.length) search.zone = 'results';
      applySearchFocus();
    })
    .catch(function (e) {
      if (seq === search.seq) $('search-msg').textContent = 'تعذر البحث: ' + e.message;
    });
}
function moveSearch(dx, dy) {
  if (search.zone === 'filters') {
    if (dy > 0) search.zone = historyVisible() ? 'history' : 'kb';
    else if (dx) search.filterFocus = Math.max(0,
      Math.min(FILTER_DEFS.length - 1, search.filterFocus + dx));
  } else if (search.zone === 'history') {
    if (dy < 0) search.zone = 'filters';
    else if (dy > 0) search.zone = 'kb';
    else if (dx) search.histFocus = Math.max(0,
      Math.min((search.histItems || []).length - 1, (search.histFocus || 0) + dx));
  } else if (search.zone === 'kb') {
    if (dy < 0 && search.kbRow === 0) {
      search.zone = historyVisible() ? 'history' : 'filters';
      applySearchFocus(); return;
    }
    var rows = kbRows();
    /* Results sit visually left of the keyboard. Arabic kb: left edge is
       the last column; English kb (LTR): left edge is column 0. */
    var atLeftEdge = search.lang === 'ar'
      ? search.kbCol >= rows[search.kbRow].length - 1
      : search.kbCol <= 0;
    if (dx > 0 && atLeftEdge && search.items.length) {
      search.zone = 'results';  /* visual left edge -> results grid */
    } else {
      /* dx>0 = physical Left. Arabic kb col grows visually left;
         English kb col grows visually right. */
      search.kbCol += search.lang === 'ar' ? dx : -dx;
      search.kbRow += dy;
    }
  } else {
    if (dx < 0 && search.focus % SEARCH_COLS === 0) {
      search.zone = 'kb';       /* visual right edge -> back to keyboard */
    } else {
      var next = search.focus + dx + dy * SEARCH_COLS;
      search.focus = Math.max(0, Math.min(search.items.length - 1, next));
    }
  }
  applySearchFocus();
}

/* ---------- details + episodes ---------- */
var currentAnime = null, episodes = [], epFocus = 0, epEls = [];
var detailsZone = 'eps';  /* eps | actions | similar */
var similar = { items: [], focus: 0, els: [], forId: '' };
var detailsAction = 0;  /* 0 fav, 1 later */
var pendingResumeAt = 0;
var pendingEpisodeId = '';
var EP_COLS = 2, EP_ROW_H = 134;
var epDisplay = [];  /* episodes in shown order; `episodes` stays ascending
                        so next/previous-episode logic is unaffected */
function epSortDesc() { return setting('epSortDesc', false) === true; }
function refreshSortBtn() {
  $('ep-sort-btn').textContent = epSortDesc()
    ? 'الترتيب: من الأخيرة ↓' : 'الترتيب: من الأولى ↑';
  $('ep-sort-btn').classList.toggle('focused', detailsZone === 'sort');
}
function focusedEpisode() { return epDisplay[epFocus] || null; }

function refreshFavBtn() {
  var on = currentAnime && isFav(currentAnime._id);
  $('fav-btn').textContent = on ? '★ في المفضلة' : 'أضف للمفضلة';
  $('fav-btn').classList.toggle('on', !!on);
  $('fav-btn').classList.toggle('focused',
    detailsZone === 'actions' && detailsAction === 0);
  var later = currentAnime && isLater(currentAnime._id);
  $('later-btn').textContent = later ? '🕐 في المشاهدة لاحقًا' : 'المشاهدة لاحقًا';
  $('later-btn').classList.toggle('on', !!later);
  $('later-btn').classList.toggle('focused',
    detailsZone === 'actions' && detailsAction === 1);
}
function openDetails(item) {
  detailsZone = 'eps';
  similar = { items: [], focus: 0, els: [], forId: '' };
  $('similar-track').innerHTML = '';
  $('similar-title').classList.add('hidden');
  $('details-inner').classList.remove('sim');
  pendingResumeAt = item._resumeAt || 0;
  pendingEpisodeId = item._epId || '';
  currentAnime = item;
  show('details');
  $('details-poster').src = posterOf(item);
  $('details-backdrop').src = backdropOf(item);
  $('details-title').textContent = titleOf(item);
  $('details-sub').textContent = subOf(item);
  $('details-story').textContent =
    String(item.story || '').replace(/<[^>]+>/g, '');
  $('episodes').innerHTML = '';
  epEls = [];
  refreshFavBtn();
  $('details-loading').classList.remove('hidden');
  $('details-loading').textContent = 'جارٍ تحميل الحلقات…';
  getDoc('anime_list/' + encodeURIComponent(item._id))
    .then(function (doc) {
      if (!doc || view !== 'details') return;
      currentAnime = doc;
      refreshFavBtn();
      $('details-title').textContent = titleOf(doc);
      $('details-sub').textContent = subOf(doc);
      $('details-story').textContent =
        String(doc.story || doc.description || '').replace(/<[^>]+>/g, '');
      if (posterOf(doc)) $('details-poster').src = posterOf(doc);
      if (backdropOf(doc)) $('details-backdrop').src = backdropOf(doc);
      loadSimilar(doc);
    })
    .catch(function () { /* header from card data is enough */ });
  loadEpisodes(item._id);
  if (item.tags && item.tags.length) loadSimilar(item);
}
function episodeRecord(doc, i) {
  var num = doc.episode_number || doc.episodeNumber || doc.episode || doc.number;
  var name = doc.name || doc.episode_name || doc.title || '';
  return {
    id: doc.doc_id || doc._id,
    number: num != null ? num : i + 1,
    name: name,
    label: 'الحلقة ' + (num != null ? num : i + 1),
    sort: doc.sortOrder || doc.sort_order || doc.sort || 0
  };
}
function loadEpisodes(animeId) {
  fetchJson(FS + '/anime_list/' + encodeURIComponent(animeId) + '/episodes?pageSize=1000')
    .then(function (res) {
      episodes = (res.documents || []).map(docHit).map(episodeRecord);
      if (!episodes.length) return loadEpisodeSummary(animeId);
      finishEpisodes();
    })
    .catch(function () {
      loadEpisodeSummary(animeId).catch(function (e) {
        $('details-loading').textContent = 'تعذر تحميل الحلقات: ' + e.message;
      });
    });
}
function loadEpisodeSummary(animeId) {
  return getDoc('anime_list/' + encodeURIComponent(animeId) + '/episodes_summery/summery')
    .then(function (doc) {
      episodes = ((doc && doc.episodes) || []).map(function (ep, i) {
        ep._id = ep.doc_id || ep.id || String(i + 1);
        return episodeRecord(ep, i);
      });
      finishEpisodes();
    });
}
function finishEpisodes() {
  episodes.sort(function (a, b) {
    return (a.sort || a.number || 0) - (b.sort || b.number || 0);
  });
  epFocus = 0;
  $('details-loading').classList.add('hidden');
  buildEpisodes();
  if (pendingEpisodeId) {
    var want = String(pendingEpisodeId);
    pendingEpisodeId = '';
    for (var i = 0; i < epDisplay.length; i++) {
      if (String(epDisplay[i].id) === want) {
        epFocus = i;
        applyEpisodeFocus();
        openServers(epDisplay[i]);
        break;
      }
    }
  }
}
function buildEpisodes() {
  epDisplay = epSortDesc() ? episodes.slice().reverse() : episodes.slice();
  var wrap = $('episodes');
  wrap.innerHTML = '';
  var cw = getCW();
  epEls = epDisplay.slice(0, 600).map(function (ep) {
    var el = document.createElement('div');
    el.className = 'ep';
    var badge = document.createElement('div');
    badge.className = 'badge';
    badge.textContent = ep.number;
    el.appendChild(badge);
    var txt = document.createElement('div');
    txt.className = 'txt';
    var n = document.createElement('div');
    n.className = 'n';
    n.textContent = ep.label;
    txt.appendChild(n);
    var nm = document.createElement('div');
    nm.className = 'nm';
    nm.textContent = (ep.name && ep.name !== ep.label) ? ep.name : '';
    txt.appendChild(nm);
    el.appendChild(txt);
    if (currentAnime && isWatched(currentAnime._id, ep.id)) {
      var wk = document.createElement('div');
      wk.className = 'watched';
      wk.textContent = '✓';
      el.appendChild(wk);
    }
    if (currentAnime) {
      for (var i = 0; i < cw.length; i++) {
        if (String(cw[i].animeId) === String(currentAnime._id) &&
            String(cw[i].episodeId) === String(ep.id) && cw[i].duration) {
          var prog = document.createElement('div');
          prog.className = 'prog';
          var fill = document.createElement('i');
          fill.style.width =
            Math.min(100, cw[i].position / cw[i].duration * 100) + '%';
          prog.appendChild(fill);
          el.appendChild(prog);
          break;
        }
      }
    }
    wrap.appendChild(el);
    return el;
  });
  if (!episodes.length) wrap.innerHTML = '<div class="msg">لا توجد حلقات</div>';
  $('episodes-title').textContent =
    'الحلقات' + (episodes.length ? ' (' + episodes.length + ')' : '');
  refreshSortBtn();
  applyEpisodeFocus();
}
function applyEpisodeFocus() {
  epEls.forEach(function (el, i) {
    el.classList.toggle('focused', detailsZone === 'eps' && i === epFocus);
  });
  refreshFavBtn();
  refreshSortBtn();
  var row = Math.floor(epFocus / EP_COLS);
  $('episodes').style.transform =
    'translate3d(0,' + (-Math.max(0, row - 1) * EP_ROW_H) + 'px,0)';
}
function loadSimilar(item) {
  var tags = (item.tags || []).slice(0, 3);
  if (!tags.length || similar.forId === String(item._id)) return;
  similar.forId = String(item._id);
  runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details', 'tags']
      .map(function (f) { return { fieldPath: f }; }) },
    where: { fieldFilter: { field: { fieldPath: 'tags' }, op: 'ARRAY_CONTAINS_ANY',
             value: { arrayValue: { values: tags.map(function (t) {
               return { stringValue: t }; }) } } } },
    limit: 24
  }).then(function (items) {
    if (view !== 'details' || !currentAnime ||
        String(currentAnime._id) !== String(item._id)) return;
    similar.items = items.filter(function (i) {
      return String(i._id) !== String(item._id) && !itemLocked(i);
    }).map(function (i) {
      i._shared = (i.tags || []).filter(function (t) {
        return tags.indexOf(t) !== -1; }).length;
      return i;
    }).sort(function (a, b) {
      if (b._shared !== a._shared) return b._shared - a._shared;
      return ((a.details && a.details.mal_rank) || 99999) -
             ((b.details && b.details.mal_rank) || 99999);
    }).slice(0, 12);
    similar.focus = 0;
    var track = $('similar-track');
    track.innerHTML = '';
    similar.els = similar.items.map(function (it, i) {
      var card = document.createElement('div');
      card.className = 'sim-card';
      var box = document.createElement('div');
      box.className = 'poster';
      box.appendChild(posterImg(posterOf(it), i < 8));
      var ring = document.createElement('div');
      ring.className = 'ring';
      box.appendChild(ring);
      card.appendChild(box);
      var t = document.createElement('div');
      t.className = 't';
      t.textContent = titleOf(it);
      card.appendChild(t);
      track.appendChild(card);
      return card;
    });
    $('similar-title').classList.toggle('hidden', !similar.items.length);
    applySimilarFocus();
  }).catch(function () { /* similar row is optional */ });
}
function applySimilarFocus() {
  similar.els.forEach(function (el, i) {
    el.classList.toggle('focused', detailsZone === 'similar' && i === similar.focus);
  });
  var shift = Math.max(0, similar.focus - 4) * 168;
  $('similar-track').style.transform = 'translate3d(' + shift + 'px,0,0)';
  $('details-inner').classList.toggle('sim', detailsZone === 'similar');
}
function moveEpisodes(dx, dy) {
  if (detailsZone === 'similar') {
    if (dy < 0) { detailsZone = 'eps'; applyEpisodeFocus(); applySimilarFocus(); return; }
    if (dx) similar.focus = Math.max(0,
      Math.min(similar.items.length - 1, similar.focus + dx));
    applySimilarFocus();
    return;
  }
  if (detailsZone === 'actions') {
    if (dy > 0) detailsZone = 'sort';
    else if (dx) detailsAction = Math.max(0, Math.min(1, detailsAction + dx));
    applyEpisodeFocus();
    return;
  }
  if (detailsZone === 'sort') {
    if (dy > 0) detailsZone = 'eps';
    else if (dy < 0) detailsZone = 'actions';
    applyEpisodeFocus();
    return;
  }
  if (dy < 0 && epFocus < EP_COLS) { detailsZone = 'sort'; applyEpisodeFocus(); return; }
  if (dy > 0 && epFocus + EP_COLS >= epDisplay.length && similar.items.length) {
    detailsZone = 'similar'; applyEpisodeFocus(); applySimilarFocus(); return;
  }
  if (!epDisplay.length) return;
  epFocus = Math.max(0, Math.min(epDisplay.length - 1, epFocus + dx + dy * EP_COLS));
  applyEpisodeFocus();
}

/* ---------- servers ---------- */
var servers = [], serverFocus = 0, serverEls = [];
function parseSizeBytes(v) {
  if (v == null || v === '') return 0;
  if (typeof v === 'number') return v > 0 ? v : 0;
  var m = String(v).replace(/,/g, '').match(/([\d.]+)\s*(KB|MB|GB|B)?/i);
  if (!m) return 0;
  var n = parseFloat(m[1]);
  var unit = (m[2] || 'B').toUpperCase();
  if (unit === 'GB') n *= 1073741824;
  else if (unit === 'MB') n *= 1048576;
  else if (unit === 'KB') n *= 1024;
  return Math.round(n);
}
function serverRecord(s) {
  return {
    name: s.name || '', link: s.link || '', quality: s.quality || '',
    /* Catalog payload currently has no size field (verified live);
       keep reading it in case upstream adds one. */
    size: parseSizeBytes(s.size || s.file_size || s.fileSize || s.filesize),
    direct: s.direct_link === true || s.directLink === true,
    visible: s.visible == null ? true : s.visible === true
  };
}
function fetchServers(ep) {
  var base = 'anime_list/' + encodeURIComponent(currentAnime._id) +
             '/episodes/' + encodeURIComponent(ep.id);
  return getDoc(base + '/servers2/all_servers')
    .then(function (doc) {
      var list = doc && Array.isArray(doc.servers) ? doc.servers.map(serverRecord) : null;
      if (list && list.length) return list;
      return runQuery({
        from: [{ collectionId: 'servers' }],
        where: { compositeFilter: { op: 'AND', filters: [
          { fieldFilter: { field: { fieldPath: 'name' }, op: 'NOT_EQUAL', value: { stringValue: '' } } },
          { fieldFilter: { field: { fieldPath: 'visible' }, op: 'EQUAL', value: { booleanValue: true } } }
        ] } },
        limit: 20
      }, base).then(function (rows) { return rows.map(serverRecord); });
    })
    .then(function (list) {
      return list.filter(function (sv) { return sv.visible && sv.name && sv.link; });
    });
}
function openServers(ep, autoPlay) {
  show('servers');
  $('servers-title').textContent = titleOf(currentAnime) + ' — ' + ep.label +
    (ep.name && ep.name !== ep.label ? ' • ' + ep.name : '');
  $('servers').innerHTML = '';
  serverEls = [];
  $('servers-loading').classList.remove('hidden');
  $('servers-loading').textContent = 'جارٍ تحميل السيرفرات…';
  fetchServers(ep)
    .then(function (list) {
      servers = list;
      serverFocus = prefIndex(servers);  /* preferred quality/server first */
      $('servers-loading').classList.add('hidden');
      buildServers();
      if (autoPlay && servers.length) playServer(servers[serverFocus], ep);
      else probeServers(ep);  /* size + response time, filled in async */
    })
    .catch(function (e) {
      $('servers-loading').textContent = 'تعذر تحميل السيرفرات: ' + e.message;
    });
}
function buildServers() {
  var wrap = $('servers');
  wrap.innerHTML = '';
  serverEls = servers.map(function (s) {
    var el = document.createElement('div');
    el.className = 'server';
    el.innerHTML = esc(s.name) + ' <span class="q">' + esc(s.quality) + '</span>' +
      '<span class="meta">جارٍ قياس الحجم وسرعة الاستجابة…</span>';
    wrap.appendChild(el);
    return el;
  });
  if (!servers.length) wrap.innerHTML = '<div class="msg">لا توجد سيرفرات</div>';
  applyServerFocus();
}
function applyServerFocus() {
  serverEls.forEach(function (el, i) {
    el.classList.toggle('focused', i === serverFocus);
  });
  $('servers').style.transform =
    'translate3d(0,' + (-Math.max(0, serverFocus - 5) * 134) + 'px,0)';
}

/* Server comparison: file size + response time per server, measured
   lazily after the list renders (never blocks it), max 3 in parallel,
   cached for the session per episode+link. Size sources, in order:
   catalog field (absent today), MediaFire page text / GoFile API item
   (captured during resolve), HEAD Content-Length, Range total.
   «استجابة» is resolve+headers time — a responsiveness proxy, not
   measured download throughput, and is labeled as such. */
var serverProbeCache = {}, serverProbeGen = 0;
function fmtSize(bytes) {
  if (!bytes) return '';
  if (bytes >= 1073741824) return (bytes / 1073741824).toFixed(2) + ' GB';
  if (bytes >= 1048576) return (bytes / 1048576).toFixed(1) + ' MB';
  return Math.round(bytes / 1024) + ' KB';
}
function fmtMs(ms) {
  return ms >= 1000 ? (ms / 1000).toFixed(1) + ' ث' : Math.round(ms) + 'ms';
}
function probeTimeout(promise, ms) {
  return Promise.race([promise, new Promise(function (_, reject) {
    setTimeout(function () { reject(new Error('timeout')); }, ms);
  })]);
}
function headSize(url) {
  return fetch(url, { method: 'HEAD', redirect: 'follow' }).then(function (r) {
    var len = parseInt(r.headers.get('content-length') || '', 10);
    if (r.ok && len > 0) return len;
    throw new Error('no-length');
  }).catch(function () {
    /* Some hosts refuse HEAD (MediaFire direct: 403) or omit length;
       a 1-byte Range GET exposes the total in Content-Range. Headers
       arrive before the body, so cancel immediately on a 200. */
    return fetch(url, { headers: { Range: 'bytes=0-0' }, redirect: 'follow' })
      .then(function (r) {
        var total = 0;
        var cr = r.headers.get('content-range') || '';
        var m = cr.match(/\/(\d+)\s*$/);
        if (m) total = parseInt(m[1], 10);
        else if (r.status === 200)
          total = parseInt(r.headers.get('content-length') || '', 10) || 0;
        try { if (r.body && r.body.cancel) r.body.cancel(); } catch (e) {}
        return total;
      });
  });
}
function probeOne(server) {
  var t0 = Date.now();
  var savedCookie = player.goFileCookie;
  return probeTimeout(resolveStreamMeta(server), 9000).then(function (meta) {
    if (meta.size || server.size)
      return { size: meta.size || server.size, ms: Date.now() - t0 };
    return probeTimeout(headSize(meta.url), 9000).then(function (size) {
      return { size: size || 0, ms: Date.now() - t0 };
    }, function () {
      return { size: 0, ms: Date.now() - t0 };
    });
  }).then(function (res) {
    player.goFileCookie = savedCookie;  /* probe must not leak GF cookie */
    return res;
  }, function () {
    player.goFileCookie = savedCookie;
    return { size: 0, ms: 0, failed: true };
  });
}
function probeServers(ep) {
  var gen = ++serverProbeGen;
  var queue = servers.map(function (s, i) { return i; });
  function keyOf(s) {
    return String(currentAnime && currentAnime._id) + '|' +
           String(ep && ep.id) + '|' + s.link;
  }
  function paint() {
    if (gen !== serverProbeGen || view !== 'servers') return;
    var done = servers.map(function (s) { return serverProbeCache[keyOf(s)]; });
    var measured = done.filter(function (d) { return d && !d.failed && d.ms; });
    var sized = done.filter(function (d) { return d && d.size; });
    var fastest = measured.length > 1
      ? Math.min.apply(null, measured.map(function (d) { return d.ms; })) : 0;
    var smallest = sized.length > 1
      ? Math.min.apply(null, sized.map(function (d) { return d.size; })) : 0;
    servers.forEach(function (s, i) {
      var el = serverEls[i];
      if (!el) return;
      var meta = el.querySelector('.meta');
      if (!meta) return;
      var d = done[i];
      if (!d) { meta.textContent = 'جارٍ قياس الحجم وسرعة الاستجابة…'; return; }
      if (d.failed) { meta.textContent = 'تعذر القياس'; return; }
      var parts = [];
      parts.push(d.size ? fmtSize(d.size) : 'الحجم غير معروف');
      if (d.ms) parts.push('استجابة ' + fmtMs(d.ms));
      var html = esc(parts.join('  •  '));
      if (fastest && d.ms === fastest) html += '<span class="badge">الأسرع</span>';
      /* MF size is page text rounded to 0.01MB, PD is exact bytes;
         treat near-equal sizes as tied for the badge. */
      if (smallest && d.size && d.size <= smallest + 102400)
        html += '<span class="badge">الأصغر</span>';
      meta.innerHTML = html;
    });
  }
  paint();
  function worker() {
    if (gen !== serverProbeGen) return;
    var i = queue.shift();
    if (i == null) return;
    var s = servers[i];
    var key = keyOf(s);
    if (serverProbeCache[key]) { worker(); return; }
    probeOne(s).then(function (res) {
      serverProbeCache[key] = res;
      paint();
      worker();
    });
  }
  for (var w = 0; w < 3; w++) worker();
}

/* ---------- stream resolution ---------- */
function isDirectMedia(url) {
  return /\.(m3u8|mp4|mkv|webm|m4v|mov|ts)(\?|#|$)/i.test(url) ||
         url.indexOf('/api/file/') !== -1;
}
function resolveStream(server) {
  return resolveStreamMeta(server).then(function (meta) { return meta.url; });
}
/* Same resolution, plus file size when the source page/API states it
   (MediaFire page text, GoFile item) so probing needs no extra HEAD. */
function resolveStreamMeta(server) {
  var link = server.link;
  if (/gofile\.io/i.test(link) && !/\.gofile\.io\/download\//i.test(link))
    return resolveGoFile(link);
  if (server.direct || isDirectMedia(link))
    return Promise.resolve({ url: link, size: 0 });
  var pd = link.match(/pixeldrain\.(?:com|net)\/(?:u|api\/file)\/([A-Za-z0-9_-]+)/i);
  if (pd) return Promise.resolve({
    url: 'https://pixeldrain.com/api/file/' + pd[1], size: 0 });
  if (/mediafire\.com\/(file|file_premium|download)\//i.test(link)) {
    return fetch(link).then(function (r) { return r.text(); }).then(function (html) {
      var m = html.match(/href="(https?:\/\/download[^"]+)"/i) ||
              html.match(/"(https?:\/\/[^"]*mediafireusercontent\.com[^"]*)"/i);
      if (!m) throw new Error('لم يتم العثور على رابط MediaFire المباشر');
      var sz = html.match(/File size:\s*<span>([\d.]+\s*(?:KB|MB|GB))<\/span>/i) ||
               html.match(/Download\s*\(([\d.]+\s*(?:KB|MB|GB))\)/i);
      return { url: m[1].replace(/&amp;/g, '&'),
               size: sz ? parseSizeBytes(sz[1]) : 0 };
    });
  }
  if (/streamtape|strtape/i.test(link)) {
    return fetch(link).then(function (r) { return r.text(); }).then(function (html) {
      var m = html.match(/get_video\?[^"' ]+/i);
      if (!m) throw new Error('لم يتم العثور على رابط Streamtape');
      return { url: 'https://streamtape.com/' + m[0].replace(/&amp;/g, '&'),
               size: 0 };
    });
  }
  if (/gofile\.io/i.test(link)) return resolveGoFile(link);
  return Promise.reject(new Error('سيرفر غير مدعوم بعد: ' + server.name));
}


/* GoFile: port of Flutter _resolveGoFile (guest account + website token).
   Token payload uses the UA the server will actually see (navigator UA),
   since fetch cannot override User-Agent/Origin/Referer in a web app. */
function sha256Hex(ascii) {
  function rr(v, a) { return (v >>> a) | (v << (32 - a)); }
  var maxWord = Math.pow(2, 32), result = '';
  var words = [], bitLen = ascii.length * 8;
  var hash = sha256Hex.h = sha256Hex.h || [], k = sha256Hex.k = sha256Hex.k || [];
  var primeCounter = k.length, isComposite = {};
  for (var candidate = 2; primeCounter < 64; candidate++) {
    if (!isComposite[candidate]) {
      for (var i = 0; i < 313; i += candidate) isComposite[i] = candidate;
      hash[primeCounter] = (Math.pow(candidate, .5) * maxWord) | 0;
      k[primeCounter++] = (Math.pow(candidate, 1 / 3) * maxWord) | 0;
    }
  }
  ascii += '\x80';
  while (ascii.length % 64 - 56) ascii += '\x00';
  for (var i2 = 0; i2 < ascii.length; i2++) {
    var j = ascii.charCodeAt(i2);
    if (j >> 8) return '';  /* ASCII only; payload is ASCII */
    words[i2 >> 2] |= j << ((3 - i2) % 4) * 8;
  }
  words[words.length] = ((bitLen / maxWord) | 0);
  words[words.length] = bitLen;
  for (var block = 0; block < words.length;) {
    var w = words.slice(block, block += 16), oldHash = hash;
    hash = hash.slice(0, 8);
    for (var i3 = 0; i3 < 64; i3++) {
      var w15 = w[i3 - 15], w2 = w[i3 - 2];
      var a = hash[0], e = hash[4];
      var temp1 = hash[7]
        + (rr(e, 6) ^ rr(e, 11) ^ rr(e, 25))
        + ((e & hash[5]) ^ ((~e) & hash[6])) + k[i3]
        + (w[i3] = (i3 < 16) ? w[i3] : (
            w[i3 - 16]
            + (rr(w15, 7) ^ rr(w15, 18) ^ (w15 >>> 3))
            + w[i3 - 7]
            + (rr(w2, 17) ^ rr(w2, 19) ^ (w2 >>> 10))
          ) | 0);
      var temp2 = (rr(a, 2) ^ rr(a, 13) ^ rr(a, 22))
        + ((a & hash[1]) ^ (a & hash[2]) ^ (hash[1] & hash[2]));
      hash = [(temp1 + temp2) | 0].concat(hash);
      hash[4] = (hash[4] + temp1) | 0;
    }
    for (var i4 = 0; i4 < 8; i4++) hash[i4] = (hash[i4] + oldHash[i4]) | 0;
  }
  for (var i5 = 0; i5 < 8; i5++) {
    for (var j5 = 3; j5 + 1; j5--) {
      var b = (hash[i5] >> (j5 * 8)) & 255;
      result += ((b < 16) ? '0' : '') + b.toString(16);
    }
  }
  return result;
}
var goFileTokenCache = { token: '', expires: 0 };
function goFileToken(forceNew) {
  if (!forceNew && goFileTokenCache.token && Date.now() < goFileTokenCache.expires) {
    /* Re-arm the cookie on cache hits too: server probing creates the
       token and restores player.goFileCookie to '', so playback used
       the cached token with NO cookie and GoFile served an HTML page
       to AVPlay («player doesn't support it»). */
    player.goFileCookie = 'accountToken=' + goFileTokenCache.token;
    return Promise.resolve(goFileTokenCache.token);
  }
  var attempt = function () {
    return fetchJson('https://api.gofile.io/accounts', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}'
    });
  };
  return attempt().catch(function () { return attempt(); }).then(function (res) {
    var token = res && res.data && res.data.token;
    if (!token)
      throw new Error('GoFile: تعذر إنشاء جلسة الضيف، اختر سيرفرًا آخر');
    goFileTokenCache = { token: token, expires: Date.now() + 5 * 60 * 1000 };
    player.goFileCookie = 'accountToken=' + token;
    return token;
  }, function () {
    throw new Error('GoFile: لا استجابة من الخادم عند إنشاء الجلسة، اختر سيرفرًا آخر');
  });
}
function goFileContents(contentId, token, lang) {
  var bucket = Math.floor(Date.now() / 1000 / 14400);
  var wt = sha256Hex(navigator.userAgent + '::' + lang + '::' + token +
                     '::' + bucket + '::12af056dacea0b');
  return fetch('https://api.gofile.io/contents/' + encodeURIComponent(contentId) +
               '?page=1&pageSize=100&sortField=name&sortDirection=1', {
    headers: { 'Accept': 'application/json',
               'Authorization': 'Bearer ' + token,
               'X-Website-Token': wt, 'X-BL': lang }
  }).then(function (r) {
    return r.json().catch(function () { return {}; }).then(function (body) {
      return { http: r.status, status: body.status || '', data: body.data || null };
    });
  }, function () {
    throw new Error('GoFile: لا استجابة من الخادم عند جلب الملف، اختر سيرفرًا آخر');
  });
}
function goFileDirect(item) {
  if (!item) return '';
  if (item.link) return item.link;
  if (item.directLink) return item.directLink;
  if (item.directLinks) {
    for (var key in item.directLinks) {
      var v = item.directLinks[key];
      if (v && v.link) return v.link;
    }
  }
  return '';
}
function goFileChildren(data) {
  if (!data) return [];
  if (data.type === 'file' || goFileDirect(data)) return [data];
  if (data.children) {
    return Array.isArray(data.children) ? data.children
      : Object.keys(data.children).map(function (k) { return data.children[k]; });
  }
  return [];
}
function resolveGoFile(link) {
  /* Direct CDN link still needs the accountToken cookie (verified:
     without it GoFile 302-redirects to an HTML page). */
  if (/\.gofile\.io\/download\//i.test(link))
    return goFileToken().then(function (t) {
      return { url: link, size: 0, cookie: 'accountToken=' + t };
    });
  var m = link.match(/gofile\.io\/(?:d|c|f)\/([A-Za-z0-9_-]+)/i) ||
          link.match(/gofile\.io\/([A-Za-z0-9_-]+)\/?$/i);
  if (!m) return Promise.reject(new Error('GoFile: رابط غير مفهوم، اختر سيرفرًا آخر'));
  var contentId = m[1];
  var fetchWithFallbacks = function (token) {
    return goFileContents(contentId, token, 'ar').then(function (res) {
      if (res.http === 401 || res.status === 'error-token')
        return goFileToken(true).then(function (t2) {
          token = t2;
          return goFileContents(contentId, t2, 'ar');
        });
      return res;
    }).then(function (res) {
      if (res.status === 'error-notPremium' || res.status === 'error-wt')
        return goFileContents(contentId, token, 'en-US');
      return res;
    }).then(function (res) { res._token = token; return res; });
  };
  return goFileToken().then(fetchWithFallbacks).then(function (res) {
    if (res.status === 'error-notFound')
      throw new Error('GoFile: الملف غير موجود أو تم حذفه، اختر سيرفرًا آخر');
    if (res.status === 'error-rateLimit')
      throw new Error('GoFile: تقييد مؤقت للطلبات، انتظر قليلًا أو اختر سيرفرًا آخر');
    if (res.status === 'error-wt' || res.status === 'error-notPremium' ||
        res.http === 401)
      throw new Error('GoFile: رفض التحقق من الجلسة، اختر سيرفرًا آخر');
    if (!res.data)
      throw new Error('GoFile: رد غير متوقع من الخادم (' +
                      (res.status || res.http) + ')، اختر سيرفرًا آخر');
    if (res.data.canAccess === false)
      throw new Error('GoFile: المجلد غير متاح أو محمي بكلمة مرور، اختر سيرفرًا آخر');
    if (res.data.isFrozen || res.data.overloaded)
      throw new Error('GoFile: الملف مجمّد أو عليه ضغط عالٍ حاليًا، اختر سيرفرًا آخر');
    var children = goFileChildren(res.data);
    var folders = children.filter(function (c) { return c.type === 'folder'; });
    var files = children.filter(function (c) { return c.type !== 'folder'; });
    var collect = folders.length && !files.length
      ? goFileContents(folders[0].code || folders[0].id, res._token, 'ar')
          .then(function (sub) { return goFileChildren(sub.data); })
      : Promise.resolve(files);
    return collect.then(function (items) {
      for (var i = 0; i < items.length; i++) {
        var direct = goFileDirect(items[i]);
        if (direct && isDirectMedia(direct) &&
            !/\.(zip|rar|7z)(\?|$)/i.test(items[i].name || direct))
          return { url: direct, size: parseSizeBytes(items[i].size),
                   cookie: 'accountToken=' + res._token };
      }
      throw new Error('GoFile: لم يتم العثور على فيديو قابل للتشغيل، اختر سيرفرًا آخر');
    });
  });
}

/* ---------- AVPlay ---------- */
var player = { duration: 0, position: 0, playing: false, uiTimer: null,
               ep: null, resumeAt: 0, lastSave: 0, goFileCookie: '',
               controlsFocus: -1, feedbackTimer: null, lastPos: 0,
               autoCancelledFor: '', autoShown: -1, marathonCount: 0, marathonPrompt: false, marathonFocus: 0 };
function avplay() { return (window.webapis && webapis.avplay) || null; }
function fmtTime(ms) {
  var s = Math.floor(ms / 1000);
  var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), ss = s % 60;
  function pad(n) { return (n < 10 ? '0' : '') + n; }
  return (h ? h + ':' : '') + pad(m) + ':' + pad(ss);
}
function playerUiShow() {
  $('player-ui').classList.remove('dim');
  clearTimeout(player.uiTimer);
  player.uiTimer = setTimeout(function () { $('player-ui').classList.add('dim'); }, 4000);
}
function playerMsg(t) {
  var el = $('player-msg');
  el.textContent = t || '';
  el.classList.toggle('hidden', !t);
}
function playerFeedback(t) {
  var el = $('player-feedback');
  el.textContent = t;
  el.classList.remove('hidden');
  el.style.opacity = '1';
  clearTimeout(player.feedbackTimer);
  player.feedbackTimer = setTimeout(function () {
    el.style.opacity = '0';
    setTimeout(function () { el.classList.add('hidden'); }, 320);
  }, 1400);
}
function saveProgress() {
  if (!player.ep || !currentAnime || !player.duration) return;
  var ratio = player.position / player.duration;
  var list = getCW().filter(function (e) {
    return !(String(e.animeId) === String(currentAnime._id) &&
             String(e.episodeId) === String(player.ep.id));
  });
  if (ratio >= 0.95) markWatched(currentAnime._id, player.ep.id, true);
  if (ratio > 0.02 && ratio < 0.95) {
    list.unshift({ animeId: currentAnime._id, title: titleOf(currentAnime),
      poster: posterOf(currentAnime), cover: backdropOf(currentAnime),
      episodeId: player.ep.id, episodeName: player.ep.label,
      position: player.position, duration: player.duration,
      updatedAt: Date.now() });
  }
  storeSet('aw_cw', list.slice(0, 30));
  if (ratio >= 0.95) { awTouch('cw', currentAnime._id, true); awPushRemoveCW(currentAnime._id); }
  else if (ratio > 0.02) { awTouch('cw', currentAnime._id, false); awPushProgressSoon(); }
}
function playServer(server, ep, noFallback) {
  serverProbeGen++;  /* stop pending server probes; playback owns bandwidth */
  noFallbackFlag = !!noFallback;
  player.playing = false;
  var epLabel = ep ? ep.label : '';
  player.ep = ep || null;
  player.resumeAt = pendingResumeAt || 0;
  pendingResumeAt = 0;
  player.controlsFocus = -1;
  player.lastPos = 0;
  player.autoShown = -1;
  hideAutoplay();
  applyPlayerControls();
  refreshPlayerBtns();
  savePref(server);
  show('player');
  $('player-title').textContent = titleOf(currentAnime) + ' — ' + epLabel;
  playerMsg('جارٍ تجهيز التشغيل…');
  playerUiShow();
  resolveStreamMeta(server).then(function (meta) {
    var url = meta.url;
    var av = avplay();
    if (!av) { playerMsg('AVPlay غير متاح (خارج التلفاز؟) الرابط: ' + url); return; }
    try { av.stop(); } catch (e) {}
    try { av.close(); } catch (e) {}
    av.open(url);
    av.setDisplayRect(0, 0, 1920, 1080);
    av.setListener({
      onbufferingstart: function () { playerMsg('جارٍ التحميل…'); },
      onbufferingcomplete: function () { playerMsg(''); },
      oncurrentplaytime: function (ms) {
        player.position = ms;
        if (player.duration > 0) {
          $('player-progress').style.width = (ms / player.duration * 100) + '%';
        }
        $('player-time').textContent = fmtTime(ms) + ' / ' + fmtTime(player.duration);
        if (Date.now() - player.lastSave > 5000) {
          player.lastSave = Date.now();
          saveProgress();
        }
        if (player.playing && player.lastPos && ms > player.lastPos &&
            ms - player.lastPos < 3000) {
          var st = getStats();
          st.seconds = (st.seconds || 0) + (ms - player.lastPos) / 1000;
          storeSet('aw_stats', st);
        }
        player.lastPos = ms;
        if (player.duration && player.duration - ms < 60000 && hasNextEpisode())
          playerUiShow();
        updateAutoplayCountdown(ms);
      },
      onstreamcompleted: function () {
        if (player.ep && currentAnime) markWatched(currentAnime._id, player.ep.id, true);
        saveProgress();
        hideAutoplay();
        var cancelled = player.autoCancelledFor === String(player.ep && player.ep.id);
        if (setting('marathon', false) && hasNextEpisode() && !cancelled) {
          player.marathonCount++;
          if (player.marathonCount % 3 === 0) { showMarathonPrompt(); return; }
          gotoEpisode(1);
        } else if (setting('autoplay', true) && hasNextEpisode() && !cancelled) {
          gotoEpisode(1);
        } else { stopPlayer(); show('details'); buildEpisodes(); }
      },
      onerror: function (err) {
        if (!player.playing) playbackFallback(server, ep, err);
        else playerMsg('خطأ في التشغيل: ' + err);
      }
    });
    var cookie = meta.cookie || player.goFileCookie;
    if (cookie) {
      try { av.setStreamingProperty('COOKIE', cookie); } catch (e) {}
      try { av.setStreamingProperty('USER_AGENT',
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 ' +
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'); } catch (e) {}
      player.goFileCookie = '';
    }
    av.prepareAsync(function () {
      player.duration = av.getDuration();
      if (player.resumeAt > 10000 &&
          (!player.duration || player.resumeAt < player.duration - 15000)) {
        try { av.seekTo(player.resumeAt); } catch (e) {}
        playerFeedback('استكمال من ' + fmtTime(player.resumeAt));
      }
      player.resumeAt = 0;
      av.play();
      player.playing = true;
      applySpeed(true);
      applySubtitles(true);
      refreshPlayerBtns();
      playerMsg('');
    }, function (err) { playbackFallback(server, ep, err); });
  }).catch(function (e) {
    if (!playbackFallback(server, ep, e.message)) playerMsg(e.message);
  });
}
/* AVPlay rejected the stream (e.g. GoFile HTML redirect if the cookie
   was refused): switch once to same-quality MF/PD from this episode's
   server list instead of dead-ending on an error. */
var noFallbackFlag = false;
function playbackFallback(server, ep, err) {
  var state = '';
  try { var av = avplay(); if (av) state = av.getState(); } catch (e) {}
  var detail = ' (' + err + (state ? ' / ' + state : '') + ')';
  if (!noFallbackFlag && ep && servers && servers.length) {
    var fam = serverFamily(server.name);
    var alt = null;
    ['MF', 'PD'].forEach(function (want) {
      if (alt) return;
      servers.forEach(function (sv) {
        if (!alt && serverFamily(sv.name) === want &&
            sv.quality === server.quality) alt = sv;
      });
    });
    if (!alt) servers.forEach(function (sv) {
      if (!alt && serverFamily(sv.name) !== fam &&
          ['MF', 'PD'].indexOf(serverFamily(sv.name)) !== -1) alt = sv;
    });
    if (alt) {
      showToast('تعذر تشغيل سيرفر ' + server.name + detail +
                '، تم التبديل إلى ' + alt.name + ' ' + alt.quality);
      playServer(alt, ep, true);
      return true;
    }
  }
  playerMsg('تعذر تشغيل الفيديو' + detail + ' — جرّب سيرفرًا آخر');
  return false;
}
function hideAutoplay() {
  $('autoplay-countdown').classList.add('hidden');
  player.autoShown = -1;
}
function updateAutoplayCountdown(ms) {
  if ((!setting('autoplay', true) && !setting('marathon', false)) ||
      !hasNextEpisode() || !player.duration) {
    hideAutoplay(); return;
  }
  if (player.autoCancelledFor === String(player.ep && player.ep.id)) {
    hideAutoplay(); return;
  }
  var remain = Math.ceil((player.duration - ms) / 1000);
  if (remain > 10 || remain < 0) { if (remain > 10) hideAutoplay(); return; }
  if (remain !== player.autoShown) {
    player.autoShown = remain;
    var el = $('autoplay-countdown');
    el.textContent = (setting('marathon', false) ? 'ماراثون: الحلقة التالية خلال ' : 'الحلقة التالية خلال ') + remain + '… (أي زر للإلغاء)';
    el.classList.remove('hidden');
    playerUiShow();
  }
  if (remain <= 0) { hideAutoplay(); gotoEpisode(1); }
}
function showMarathonPrompt() {
  player.marathonPrompt = true;
  player.marathonFocus = 0;
  $('marathon-sub').textContent = 'شاهدت ' + player.marathonCount + ' حلقات متتالية';
  $('marathon-overlay').classList.remove('hidden');
  applyMarathonFocus();
}
function hideMarathonPrompt() {
  player.marathonPrompt = false;
  $('marathon-overlay').classList.add('hidden');
}
function applyMarathonFocus() {
  $('mbtn-continue').classList.toggle('focused', player.marathonFocus === 0);
  $('mbtn-stop').classList.toggle('focused', player.marathonFocus === 1);
}
var SPEEDS = [1, 1.25, 1.5, 2];
function applySpeed(silent) {
  var rate = setting('speed', 1);
  var av = avplay();
  var ok = false;
  if (av && typeof av.setSpeed === 'function') {
    try { av.setSpeed(rate); ok = true; } catch (e) {}
  }
  if (!silent)
    playerFeedback(ok ? 'السرعة ' + rate + 'x'
                      : 'السرعة ' + rate + 'x (غير مدعومة على هذا التلفاز؟)');
  refreshPlayerBtns();
  return ok;
}
function cycleSpeed() {
  var cur = setting('speed', 1);
  var idx = SPEEDS.indexOf(cur);
  setSetting('speed', SPEEDS[(idx + 1) % SPEEDS.length]);
  applySpeed(false);
}
/* Subtitles: apply when the stream actually carries a text track.
   Most catalog servers are hard-subbed files with no separate track;
   then we say so honestly instead of pretending. */
var SUB_SIZES = ['صغير', 'متوسط', 'كبير'];
function applySubtitles(silent) {
  var sub = setting('sub', { size: 1, bg: true });
  var av = avplay();
  var hasText = false;
  if (av && typeof av.getTotalTrackInfo === 'function') {
    try {
      var tracks = av.getTotalTrackInfo() || [];
      for (var i = 0; i < tracks.length; i++) {
        if (String(tracks[i].type).toUpperCase() === 'TEXT') {
          hasText = true;
          try { av.setSelectTrack('TEXT', tracks[i].index); } catch (e) {}
          break;
        }
      }
    } catch (e) {}
  }
  if (av && hasText && typeof av.setStreamingProperty === 'function') {
    ['SUBTITLE_FONT_SIZE', 'TEXT_FONT_SIZE'].forEach(function (key) {
      try { av.setStreamingProperty(key, String([24, 34, 46][sub.size])); } catch (e) {}
    });
    try {
      av.setStreamingProperty('SUBTITLE_BACKGROUND',
        sub.bg ? 'rgba(0,0,0,0.65)' : 'transparent');
    } catch (e) {}
  }
  if (!silent)
    playerFeedback(hasText
      ? 'الترجمة: ' + SUB_SIZES[sub.size] + (sub.bg ? ' + خلفية' : ' بدون خلفية')
      : 'لا توجد ترجمة منفصلة في هذا السيرفر (مدمجة في الفيديو)');
  refreshPlayerBtns();
  return hasText;
}
function cycleSubtitles() {
  var sub = setting('sub', { size: 1, bg: true });
  sub.size = (sub.size + 1) % 3;
  if (sub.size === 0) sub.bg = !sub.bg;
  setSetting('sub', sub);
  applySubtitles(false);
}
function refreshPlayerBtns() {
  $('pbtn-speed').textContent = 'السرعة ' + setting('speed', 1) + 'x';
  var sub = setting('sub', { size: 1, bg: true });
  $('pbtn-sub').textContent = 'الترجمة: ' + SUB_SIZES[sub.size];
  $('pbtn-auto').textContent = 'تشغيل تلقائي: ' +
    (setting('autoplay', true) ? 'يعمل' : 'متوقف');
  $('pbtn-marathon').textContent = 'ماراثون: ' +
    (setting('marathon', false) ? 'يعمل (' + player.marathonCount + ')' : 'متوقف');
}
function stopPlayer() {
  saveProgress();
  var av = avplay();
  if (av) { try { av.stop(); } catch (e) {} try { av.close(); } catch (e) {} }
  player.playing = false;
}
function togglePlay() {
  var av = avplay();
  if (!av) return;
  if (player.playing) { av.pause(); player.playing = false; }
  else { av.play(); player.playing = true; }
  playerUiShow();
}
function seekBy(deltaMs) {
  var av = avplay();
  if (!av) return;
  var target = Math.max(0, player.position + deltaMs);
  if (player.duration) target = Math.min(player.duration - 1000, target);
  av.seekTo(target);
  player.position = target;
  playerUiShow();
}
function skipIntro() {
  seekBy(85000);
  playerFeedback('تخطي المقدمة +٨٥ ثانية');
}
/* Number keys 0-9 jump to 0%-90% of the episode (5 = halfway). */
function seekToPercent(digit) {
  var av = avplay();
  if (!av) return;
  if (!player.duration) { playerFeedback('جارٍ التحميل…'); playerUiShow(); return; }
  var target = Math.floor(player.duration * digit / 10);
  target = Math.max(0, Math.min(player.duration - 1000, target));
  try { av.seekTo(target); } catch (e) {}
  player.position = target;
  playerFeedback((digit * 10) + '٪ — ' + fmtTime(target) +
                 ' / ' + fmtTime(player.duration));
  playerUiShow();
}
function epIndex() {
  if (!player.ep) return epFocus;
  for (var i = 0; i < episodes.length; i++)
    if (String(episodes[i].id) === String(player.ep.id)) return i;
  return epFocus;
}
function hasNextEpisode() { return epIndex() < episodes.length - 1; }
function gotoEpisode(delta) {
  var idx = epIndex() + delta;
  if (idx < 0 || idx >= episodes.length) {
    playerFeedback(delta > 0 ? 'لا توجد حلقة تالية' : 'لا توجد حلقة سابقة');
    return;
  }
  saveProgress();
  stopPlayer();
  epFocus = epSortDesc() ? episodes.length - 1 - idx : idx;
  applyEpisodeFocus();
  pendingResumeAt = 0;
  openServers(episodes[idx], true);  /* auto-pick preferred quality/server */
}
var PLAYER_BTNS = ['pbtn-prev', 'pbtn-skip', 'pbtn-next', 'pbtn-speed', 'pbtn-sub', 'pbtn-auto', 'pbtn-marathon'];
function applyPlayerControls() {
  PLAYER_BTNS.forEach(function (id, i) {
    $(id).classList.toggle('focused', i === player.controlsFocus);
  });
}
function activatePlayerBtn() {
  if (player.controlsFocus === 0) gotoEpisode(-1);
  else if (player.controlsFocus === 1) skipIntro();
  else if (player.controlsFocus === 2) gotoEpisode(1);
  else if (player.controlsFocus === 3) cycleSpeed();
  else if (player.controlsFocus === 4) cycleSubtitles();
  else if (player.controlsFocus === 5) {
    setSetting('autoplay', !setting('autoplay', true));
    refreshPlayerBtns();
    playerFeedback('التشغيل التلقائي للحلقة التالية: ' +
      (setting('autoplay', true) ? 'يعمل' : 'متوقف'));
  }
  else if (player.controlsFocus === 6) {
    setSetting('marathon', !setting('marathon', false));
    if (!setting('marathon', false)) player.marathonCount = 0;
    refreshPlayerBtns();
    playerFeedback('وضع الماراثون: ' +
      (setting('marathon', false) ? 'يعمل — استراحة كل ٣ حلقات' : 'متوقف'));
  }
}


/* ---------- stats + settings + kids lock + backup ---------- */
var statsFocus = 0, statsItems = [];
var LOCKABLE = ['أكشن', 'كوميدي', 'دراما', 'مغامرات', 'دموي', 'رعب'];
function favoriteGenre() {
  var counts = {};
  getFavs().concat(getLater()).forEach(function (f) {
    (f.tags || []).forEach(function (t) { counts[t] = (counts[t] || 0) + 1; });
  });
  var best = '', bestN = 0;
  Object.keys(counts).forEach(function (t) {
    if (counts[t] > bestN) { best = t; bestN = counts[t]; }
  });
  return best || '—';
}
function fmtWatchTime(sec) {
  sec = Math.floor(sec || 0);
  var h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60);
  if (h) return h + ' ساعة ' + m + ' دقيقة';
  if (m) return m + ' دقيقة';
  return sec + ' ثانية';
}
function openStats() {
  show('stats');
  $('backup-code').classList.add('hidden');
  var st = getStats();
  $('stats-summary').innerHTML =
    '<div class="stat-box"><div class="v">' + esc(fmtWatchTime(st.seconds)) +
    '</div><div class="l">وقت المشاهدة الكلي</div></div>' +
    '<div class="stat-box"><div class="v">' + (st.episodes || 0) +
    '</div><div class="l">حلقة شاهدتها</div></div>' +
    '<div class="stat-box"><div class="v">' + esc(favoriteGenre()) +
    '</div><div class="l">أكتر تصنيف في قوائمك</div></div>';
  buildStatsItems();
}
function buildStatsItems() {
  var kids = getKids();
  statsItems = [
    { label: !awConfigured() ? 'حساب AnimeWitcher: المزامنة غير مفعلة في هذه النسخة'
        : awSignedIn()
          ? 'حساب AnimeWitcher: ' + (awSession.userName || awSession.email) +
            (awLastSyncAt ? ' • آخر مزامنة ' + new Date(awLastSyncAt).toLocaleTimeString('ar-EG') : '')
          : 'تسجيل الدخول بحساب AnimeWitcher للمزامنة',
      act: function () { if (!awSignedIn()) openLogin(); } }
  ];
  if (awSignedIn()) {
    statsItems.push(
      { label: 'مزامنة الآن', act: function () {
          awSyncAll(true).then(function () { if (view === 'stats') buildStatsItems(); });
        } },
      { label: 'تسجيل الخروج', act: function () { awSignOut(); } }
    );
  }
  statsItems = statsItems.concat([
    { label: 'صوت التنقل: ' + (setting('sound', true) ? 'يعمل' : 'متوقف'),
      act: function () { setSetting('sound', !setting('sound', true)); } },
    { label: 'التشغيل التلقائي للحلقة التالية: ' + (setting('autoplay', true) ? 'يعمل' : 'متوقف'),
      act: function () { setSetting('autoplay', !setting('autoplay', true)); } },
    { label: 'وضع الماراثون (استراحة كل ٣ حلقات): ' + (setting('marathon', false) ? 'يعمل' : 'متوقف'),
      act: function () { setSetting('marathon', !setting('marathon', false)); } },
    { label: 'لون الواجهة: ' + applyTheme().label,
      act: function () {
        var cur = setting('theme', 'yellow');
        var idx = THEMES.map(function (t) { return t.id; }).indexOf(cur);
        setSetting('theme', THEMES[(idx + 1) % THEMES.length].id);
        applyTheme();
      } },
    { label: 'شاشة التوقف: ' + (setting('saver', 5) ? 'بعد ' + setting('saver', 5) + ' دقائق' : 'متوقفة'),
      act: function () {
        var opts = [0, 2, 5, 10];
        var idx = opts.indexOf(setting('saver', 5));
        setSetting('saver', opts[(idx + 1) % opts.length]);
        resetIdle();
      } },
    { label: 'توفير البيانات (أقل جودة وبوسترات أصغر): ' + (dataSaver() ? 'يعمل' : 'متوقف'),
      act: function () { setSetting('datasaver', !dataSaver()); } },
    { label: 'اختصارات الأزرار الملونة: أحمر مفضلة • أصفر بحث • أزرق إعدادات • أخضر فاجئني',
      act: function () { showToast('أحمر: المفضلة — أصفر: البحث — أزرق: الإعدادات — أخضر: فاجئني (وفي المشغل: تخطي المقدمة)'); } },
    { label: 'أزرار الأرقام في المشغل: 0-9 تقفز لنسبة من الحلقة (5 = النص)',
      act: function () { showToast('في المشغل: زر 0 للبداية، 5 لنص الحلقة، 9 عند ٩٠٪ منها'); } },
    { label: 'مسح سجل البحث (' + getSearchHistory().length + ')',
      act: function () { storeSet('aw_search_hist', []); } },
    { label: kids.pin ? 'تغيير الرقم السري لوضع الأطفال' : 'تفعيل وضع الأطفال (تعيين رقم سري)',
      act: function () { openPin('set', function (pin) {
        var k = getKids(); k.pin = pinHash(pin); storeSet('aw_kids', k);
        kidsUnlocked = true; buildStatsItems();
      }); } }
  ]);
  if (kids.pin) {
    statsItems.push({ label: kidsUnlocked ? 'قفل وضع الأطفال الآن' : 'فتح القفل بالرقم السري',
      act: function () {
        if (kidsUnlocked) { kidsUnlocked = false; loadHome(); }
        else openPin('unlock', function () { kidsUnlocked = true; loadHome(); });
      } });
    LOCKABLE.forEach(function (g) {
      var on = (kids.genres || []).indexOf(g) !== -1;
      statsItems.push({ label: 'قفل تصنيف ' + g + ': ' + (on ? 'مقفل 🔒' : 'مفتوح'),
        act: function () {
          var k = getKids();
          k.genres = k.genres || [];
          if (k.genres.indexOf(g) !== -1)
            k.genres = k.genres.filter(function (x) { return x !== g; });
          else k.genres.push(g);
          storeSet('aw_kids', k);
        } });
    });
    statsItems.push({ label: 'إلغاء وضع الأطفال نهائيًا',
      act: function () { openPin('unlock', function () {
        storeSet('aw_kids', { pin: '', genres: [] });
        kidsUnlocked = false; buildStatsItems();
      }); } });
  }
  statsItems.push(
    { label: 'تصدير نسخة احتياطية (عرض الكود)', act: exportBackup },
    { label: 'استيراد نسخة احتياطية (إدخال الكود)', act: openImport }
  );
  statsFocus = Math.max(0, Math.min(statsItems.length - 1, statsFocus));
  var wrap = $('stats-list');
  wrap.innerHTML = '';
  statsItems.forEach(function (item) {
    var el = document.createElement('div');
    el.className = 'stat-item';
    el.textContent = item.label;
    item.el = el;
    wrap.appendChild(el);
  });
  applyStatsFocus();
}
function applyStatsFocus() {
  statsItems.forEach(function (item, i) {
    item.el.classList.toggle('focused', i === statsFocus);
  });
  $('stats-list').style.transform =
    'translate3d(0,' + (-Math.max(0, statsFocus - 5) * 92) + 'px,0)';
}
function backupData() {
  return { v: 1, fav: getFavs(), later: getLater(), cw: getCW(),
           watched: getWatched(), stats: getStats(),
           pref: storeGet('aw_pref', null), seen: storeGet('aw_seen_fav', {}) };
}
function exportBackup() {
  var code = btoa(unescape(encodeURIComponent(JSON.stringify(backupData()))));
  var el = $('backup-code');
  el.textContent = code;
  el.classList.remove('hidden');
  setStatus('انسخ الكود ده واحتفظ بيه (' + code.length + ' حرف)');
}
function importBackup(code) {
  try {
    var data = JSON.parse(decodeURIComponent(escape(atob(code.replace(/\s/g, '')))));
    if (!data || data.v !== 1) throw new Error('bad');
    storeSet('aw_fav', data.fav || []);
    storeSet('aw_later', data.later || []);
    storeSet('aw_cw', data.cw || []);
    storeSet('aw_watched', data.watched || {});
    storeSet('aw_stats', data.stats || { seconds: 0, episodes: 0, genres: {} });
    if (data.pref) storeSet('aw_pref', data.pref);
    storeSet('aw_seen_fav', data.seen || {});
    setStatus('تم الاستيراد بنجاح');
    openStats();
  } catch (e) {
    setStatus('كود الاستيراد غير صحيح');
  }
}
/* PIN pad overlay */
var pinState = { mode: '', value: '', focus: 4, onOk: null };
var PIN_KEYS = ['1','2','3','4','5','6','7','8','9','حذف','0','تأكيد'];
function openPin(mode, onOk) {
  pinState = { mode: mode, value: '', focus: 4, onOk: onOk };
  $('pin-title').textContent = mode === 'set'
    ? 'اختر رقمًا سريًا (٤ أرقام على الأقل)' : 'أدخل الرقم السري';
  var pad = $('pin-pad');
  pad.innerHTML = '';
  pinState.els = PIN_KEYS.map(function (k) {
    var el = document.createElement('div');
    el.className = 'pin-key';
    el.textContent = k;
    pad.appendChild(el);
    return el;
  });
  $('pin-overlay').classList.remove('hidden');
  applyPinFocus();
}
function applyPinFocus() {
  pinState.els.forEach(function (el, i) {
    el.classList.toggle('focused', i === pinState.focus);
  });
  $('pin-dots').textContent = pinState.value.replace(/./g, '●');
}
function closePin() { $('pin-overlay').classList.add('hidden'); }
function pinVisible() { return !$('pin-overlay').classList.contains('hidden'); }
function pressPin() {
  var k = PIN_KEYS[pinState.focus];
  if (k === 'حذف') pinState.value = pinState.value.slice(0, -1);
  else if (k === 'تأكيد') {
    if (pinState.mode === 'set') {
      if (pinState.value.length < 4) { $('pin-title').textContent = '٤ أرقام على الأقل'; return; }
      var cb = pinState.onOk, val = pinState.value;
      closePin(); cb(val);
    } else {
      if (pinHash(pinState.value) === getKids().pin) {
        var cb2 = pinState.onOk;
        closePin(); cb2();
      } else {
        pinState.value = '';
        $('pin-title').textContent = 'رقم سري خاطئ، حاول تاني';
      }
    }
    return;
  } else if (pinState.value.length < 8) pinState.value += k;
  applyPinFocus();
}
/* Import code keyboard (base64 alphabet) */
var importState = { value: '', focus: 0, els: [] };
var IMP_KEYS = ('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=')
  .split('').concat(['حذف', 'مسح', 'استيراد', 'إلغاء']);
function openImport() {
  importState = { value: '', focus: 0, els: [] };
  var pad = $('import-pad');
  pad.innerHTML = '';
  importState.els = IMP_KEYS.map(function (k) {
    var el = document.createElement('div');
    el.className = 'imp-key';
    el.textContent = k;
    pad.appendChild(el);
    return el;
  });
  $('import-overlay').classList.remove('hidden');
  applyImportFocus();
}
function applyImportFocus() {
  importState.els.forEach(function (el, i) {
    el.classList.toggle('focused', i === importState.focus);
  });
  $('import-text').textContent = importState.value || '…';
}
function importVisible() { return !$('import-overlay').classList.contains('hidden'); }
function pressImport() {
  var k = IMP_KEYS[importState.focus];
  if (k === 'حذف') importState.value = importState.value.slice(0, -1);
  else if (k === 'مسح') importState.value = '';
  else if (k === 'إلغاء') { $('import-overlay').classList.add('hidden'); return; }
  else if (k === 'استيراد') {
    var code = importState.value;
    $('import-overlay').classList.add('hidden');
    importBackup(code);
    return;
  } else importState.value += k;
  applyImportFocus();
}

/* ---------- account sync (official AnimeWitcher account) ----------
   Firebase Auth REST + Firestore REST, same data model as Flutter app:
   users/{documentId}/fav_anime/{animeId}, user_anime/{animeId}
   (type 'pin' = plan-to-watch), continue_watching/{animeId},
   episodes_watched/{animeId} (+ stop_times/{episodeId}), last_watched.
   documentId is resolved by querying users where uid == auth uid
   (legacy profiles may not use uid as document id).
   The Firebase API key is a client identifier injected at build time by
   the workflow from the ANIMEWITCHER_FIREBASE_API_KEY secret; it is never
   committed. Unreplaced placeholder = sync unavailable message. */
var AW_FIREBASE_API_KEY = '__AW_FIREBASE_API_KEY__';
function awConfigured() {
  return AW_FIREBASE_API_KEY && AW_FIREBASE_API_KEY.indexOf('__AW_') !== 0;
}
var awSession = storeGet('aw_session', null);
var awSyncBusy = false, awSyncQueued = false, awLastSyncAt = 0;
function awSignedIn() { return !!(awSession && awSession.refreshToken); }
function awSaveSession() {
  if (awSession) storeSet('aw_session', awSession);
  else try { localStorage.removeItem('aw_session'); } catch (e) {}
  awRefreshIndicator();
}
function awRefreshIndicator() {
  var el = $('account-status');
  if (!el) return;
  if (!awConfigured()) { el.textContent = ''; return; }
  if (!awSignedIn()) { el.textContent = '👤 غير مسجل'; return; }
  el.textContent = '👤 ' + (awSession.userName || awSession.email || 'مسجل') +
    (awSyncBusy ? ' • مزامنة…' : ' • ✓ متزامن');
}
function awMeta() { return storeGet('aw_sync_meta', { fav: {}, later: {}, cw: {}, watched: {} }); }
function awMetaSet(kind, id, patch) {
  var m = awMeta();
  m[kind] = m[kind] || {};
  var cur = m[kind][String(id)] || {};
  Object.keys(patch).forEach(function (k) { cur[k] = patch[k]; });
  m[kind][String(id)] = cur;
  storeSet('aw_sync_meta', m);
  return cur;
}
function awTouch(kind, id, deleted) {
  awMetaSet(kind, id, { u: Date.now(), deleted: !!deleted });
}
/* Conflict rule mirrors Flutter resolveAnimeWitcherSyncConflict:
   acknowledged + unchanged local -> remote wins (incl. remote deletion);
   otherwise newer timestamp wins; other account's data never uploads. */
function awResolve(localU, remoteU, meta, remoteExists) {
  var uid = awSession && awSession.uid;
  if (meta && meta.uid && uid && meta.uid !== uid)
    return remoteExists ? 'remote' : 'deleteLocal';
  var acked = meta && meta.uid === uid && meta.s > 0 && localU <= meta.s;
  if (remoteExists) {
    if (acked) return 'remote';
    return (localU > 0 && localU > remoteU) ? 'upload' : 'remote';
  }
  if (acked) return 'deleteLocal';
  return 'upload';
}
function awAuthError(code) {
  var map = {
    INVALID_LOGIN_CREDENTIALS: 'البريد أو كلمة السر غير صحيحة',
    INVALID_PASSWORD: 'البريد أو كلمة السر غير صحيحة',
    EMAIL_NOT_FOUND: 'البريد أو كلمة السر غير صحيحة',
    INVALID_EMAIL: 'أدخل بريدًا إلكترونيًا صحيحًا',
    USER_DISABLED: 'هذا الحساب موقوف',
    TOO_MANY_ATTEMPTS_TRY_LATER: 'محاولات كثيرة، حاول بعد قليل',
    TOKEN_EXPIRED: 'انتهت الجلسة، سجل الدخول من جديد',
    INVALID_REFRESH_TOKEN: 'انتهت الجلسة، سجل الدخول من جديد',
    USER_NOT_FOUND: 'انتهت الجلسة، سجل الدخول من جديد'
  };
  return map[code] || 'تعذر الاتصال بخادم الحساب';
}
function awIdentity(path, data) {
  return fetch('https://identitytoolkit.googleapis.com/v1' + path +
               '?key=' + encodeURIComponent(AW_FIREBASE_API_KEY), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(data)
  }).then(function (r) {
    return r.json().catch(function () { return {}; }).then(function (j) {
      if (!r.ok) {
        var code = String((j.error && j.error.message) || '').split(':')[0];
        throw new Error(awAuthError(code));
      }
      return j;
    });
  });
}
function awRefreshToken() {
  if (!awSignedIn()) return Promise.reject(new Error('غير مسجل'));
  if (awSession.idToken && awSession.expiresAt > Date.now() + 60000)
    return Promise.resolve(awSession.idToken);
  var body = 'grant_type=refresh_token&refresh_token=' +
             encodeURIComponent(awSession.refreshToken);
  return fetch('https://securetoken.googleapis.com/v1/token?key=' +
               encodeURIComponent(AW_FIREBASE_API_KEY), {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: body
  }).then(function (r) {
    return r.json().catch(function () { return {}; }).then(function (j) {
      if (!r.ok || !j.id_token) {
        var code = String((j.error && j.error.message) || '').split(':')[0];
        throw new Error(awAuthError(code));
      }
      awSession.idToken = j.id_token;
      awSession.refreshToken = j.refresh_token || awSession.refreshToken;
      awSession.uid = j.user_id || awSession.uid;
      awSession.expiresAt = Date.now() + (parseInt(j.expires_in, 10) || 3600) * 1000;
      awSaveSession();
      return awSession.idToken;
    });
  });
}
/* Firestore typed-value encode (decode reuses fsValue/fsFields/docHit). */
function fsEncode(v) {
  if (v === null || v === undefined) return { nullValue: null };
  if (typeof v === 'boolean') return { booleanValue: v };
  if (typeof v === 'number')
    return Number.isInteger(v) ? { integerValue: String(v) } : { doubleValue: v };
  if (Array.isArray(v)) return { arrayValue: { values: v.map(fsEncode) } };
  if (typeof v === 'object') {
    var f = {};
    Object.keys(v).forEach(function (k) { if (v[k] !== undefined) f[k] = fsEncode(v[k]); });
    return { mapValue: { fields: f } };
  }
  return { stringValue: String(v) };
}
function fsEncodeFields(obj) {
  var f = {};
  Object.keys(obj).forEach(function (k) { if (obj[k] !== undefined) f[k] = fsEncode(obj[k]); });
  return f;
}
function awFsFetch(url, opts) {
  return awRefreshToken().then(function (token) {
    opts = opts || {};
    opts.headers = opts.headers || {};
    opts.headers.Authorization = 'Bearer ' + token;
    if (opts.body) opts.headers['Content-Type'] = 'application/json';
    return fetch(url, opts).then(function (r) {
      if (r.status === 404) return null;
      return r.json().catch(function () { return {}; }).then(function (j) {
        if (!r.ok) throw new Error('خطأ مزامنة (' + r.status + ')');
        return j;
      });
    });
  });
}
function awListDocs(collectionPath) {
  var out = [];
  function page(token) {
    var url = FS + '/' + collectionPath + '?pageSize=100' +
              (token ? '&pageToken=' + encodeURIComponent(token) : '');
    return awFsFetch(url).then(function (j) {
      if (!j) return out;
      (j.documents || []).forEach(function (d) { out.push(docHit(d)); });
      return j.nextPageToken ? page(j.nextPageToken) : out;
    });
  }
  return page(null);
}
function awCommit(writes) {
  var base = FS.replace(/\/documents$/, '');
  return awFsFetch(base + '/documents:commit', {
    method: 'POST', body: JSON.stringify({ writes: writes })
  });
}
function awDocName(path) {
  return 'projects/' + PROJECT + '/databases/(default)/documents/' + path;
}
/* Merge-set fields + server timestamp field, like Flutter
   setDocumentWithServerTimestamps (updateMask = ordinary fields). */
function awSetDoc(path, fields, tsField) {
  var write = {
    update: { name: awDocName(path), fields: fsEncodeFields(fields) },
    updateMask: { fieldPaths: Object.keys(fields) }
  };
  if (tsField) write.updateTransforms =
    [{ fieldPath: tsField, setToServerValue: 'REQUEST_TIME' }];
  return awCommit([write]);
}
function awDeleteDoc(path) {
  return awFsFetch(FS + '/' + path, { method: 'DELETE' });
}
function awArrayTransform(path, field, value, append, baseFields) {
  var transform = { fieldPath: field };
  if (append) transform.appendMissingElements = { values: [fsEncode(value)] };
  else transform.removeAllFromArray = { values: [fsEncode(value)] };
  var write;
  if (baseFields) {
    write = {
      update: { name: awDocName(path), fields: fsEncodeFields(baseFields) },
      updateMask: { fieldPaths: Object.keys(baseFields) },
      updateTransforms: [transform]
    };
  } else {
    write = { transform: { document: awDocName(path), fieldTransforms: [transform] } };
  }
  return awCommit([write]);
}
function awUserRoot() { return 'users/' + awSession.documentId; }
function awCompactItem(item) {
  return {
    title: titleOf(item),
    url: 'https://animewitcher.com/watch/' + encodeURIComponent(item._id),
    posterUrl: posterOf(item) || '',
    bannerUrl: backdropOf(item) || '',
    description: String(item.story || '').replace(/<[^>]+>/g, ''),
    type: 'anime',
    catalogType: item.type || '',
    provider: 'animewitcher',
    status: 'unknown',
    year: (String((item.details || {}).year || item.year || '').match(/(19|20)\d\d/) || [null])[0]
      ? parseInt(String((item.details || {}).year || item.year).match(/(19|20)\d\d/)[0], 10) : null,
    isDubbed: false,
    score: parseFloat((item.details || {}).mal_mean) || null
  };
}
function awItemFromRemote(doc, animeId) {
  var c = doc.animewitcher_item || {};
  return {
    _id: animeId,
    name: c.title || doc.name || doc.anime_name || animeId,
    poster_uri: c.posterUrl || doc.image || doc.poster || '',
    cover_uri: c.bannerUrl || doc.banner || '',
    type: c.catalogType || doc.anime_type || doc.type || '',
    story: c.description || '',
    tags: doc.tags || []
  };
}
function awTs(v) {
  if (!v) return 0;
  var t = Date.parse(v);
  return isNaN(t) ? 0 : t;
}
function awAck(kind, id) {
  awMetaSet(kind, id, { uid: awSession.uid, s: Date.now() });
}
/* ---- push single changes (fire-and-forget with status) ---- */
function awPushFav(item, on) {
  if (!awSignedIn() || !awConfigured()) return;
  var path = awUserRoot() + '/fav_anime/' + item._id;
  var op = on ? awSetDoc(path, {
    anime_doc_id: 'anime_list/' + item._id,
    views: 0,
    name: titleOf(item),
    image: posterOf(item) || '',
    type: item.type || 'TV',
    anime_type: item.type || 'TV',
    animewitcher_item: awCompactItem(item)
  }, 'date') : awDeleteDoc(path);
  op.then(function () { awAck('fav', item._id); awRefreshIndicator(); })
    .catch(function () { setStatus('تعذر مزامنة المفضلة، ستُعاد المحاولة'); });
}
function awPushLater(item, on) {
  if (!awSignedIn() || !awConfigured()) return;
  var path = awUserRoot() + '/user_anime/' + item._id;
  var op;
  if (on) {
    op = awSetDoc(path, {
      doc_ref: 'anime_list/' + item._id,
      type: 'pin',
      views: 0,
      name: titleOf(item),
      image: posterOf(item) || '',
      anime_type: item.type || 'TV',
      animewitcher_item: awCompactItem(item)
    }, 'date');
  } else {
    /* Only delete when remote category is plan-to-watch; never wipe a
       watching/completed category set from the phone. */
    op = awFsFetch(FS + '/' + path).then(function (j) {
      if (!j) return null;
      var f = fsFields(j.fields);
      if (f.type === 'pin' || f.type === 'pinned') return awDeleteDoc(path);
      return null;
    });
  }
  op.then(function () { awAck('later', item._id); awRefreshIndicator(); })
    .catch(function () { setStatus('تعذر مزامنة المشاهدة لاحقًا'); });
}
var awProgressTimer = null;
function awPushProgressSoon() {
  if (!awSignedIn() || !awConfigured()) return;
  clearTimeout(awProgressTimer);
  awProgressTimer = setTimeout(awPushProgress, 15000);
}
function awPushProgress() {
  if (!awSignedIn() || !currentAnime || !player.ep || !player.duration) return;
  var animeId = String(currentAnime._id), epId = String(player.ep.id);
  var ratio = player.position / player.duration;
  var cloudPos = Math.max(0, player.position - 2000);
  var writes = [
    { update: { name: awDocName(awUserRoot() + '/episodes_watched/' + animeId +
                                 '/stop_times/' + epId),
                fields: fsEncodeFields({ stop_time: cloudPos }) },
      updateMask: { fieldPaths: ['stop_time'] } },
    { update: { name: awDocName(awUserRoot() + '/continue_watching/' + animeId),
                fields: fsEncodeFields({
                  episode_id: epId,
                  episode_name: player.ep.label || '',
                  episode_metadata_key: JSON.stringify([epId, player.ep.label || '', 0]),
                  episode_title: '',
                  episode_server_name: '',
                  episode_number_raw: '',
                  anime_name: titleOf(currentAnime),
                  anime_type: 'anime',
                  anime_id: animeId,
                  poster: posterOf(currentAnime) || '',
                  progress: Math.round(ratio * 100),
                  position: player.position,
                  duration: player.duration,
                  main_url: 'https://animewitcher.com/watch/' + encodeURIComponent(animeId),
                  episode_url: encodeURIComponent(animeId) + '|' + encodeURIComponent(epId),
                  episode_number: 0,
                  banner: backdropOf(currentAnime) || '',
                  provider: 'animewitcher',
                  animewitcher_item: awCompactItem(currentAnime)
                }) },
      updateMask: { fieldPaths: ['episode_id','episode_name','episode_metadata_key',
        'episode_title','episode_server_name','episode_number_raw','anime_name',
        'anime_type','anime_id','poster','progress','position','duration',
        'main_url','episode_url','episode_number','banner','provider',
        'animewitcher_item'] },
      updateTransforms: [{ fieldPath: 'date_updated', setToServerValue: 'REQUEST_TIME' }] },
    { update: { name: awDocName(awUserRoot() + '/last_watched/' + animeId),
                fields: fsEncodeFields({ anime_id: animeId }) },
      updateMask: { fieldPaths: ['anime_id'] },
      updateTransforms: [{ fieldPath: 'date', setToServerValue: 'REQUEST_TIME' }] }
  ];
  awCommit(writes)
    .then(function () { awAck('cw', animeId); awRefreshIndicator(); })
    .catch(function () { setStatus('تعذر مزامنة التقدم'); });
}
function awPushWatched(animeId, epId, on) {
  if (!awSignedIn() || !awConfigured()) return;
  var path = awUserRoot() + '/episodes_watched/' + animeId;
  var op = on
    ? awArrayTransform(path, 'episodes_watched', String(epId), true,
        { user_id: awSession.documentId, type: 'anime',
          last_episode_watched_id: String(epId) })
    : awArrayTransform(path, 'episodes_watched', String(epId), false, null);
  op.then(function () { awAck('watched', animeId); })
    .catch(function () { setStatus('تعذر مزامنة الحلقات المشاهدة'); });
}
function awPushRemoveCW(animeId) {
  if (!awSignedIn() || !awConfigured()) return;
  awDeleteDoc(awUserRoot() + '/continue_watching/' + animeId)
    .then(function () { awAck('cw', animeId); })
    .catch(function () {});
}
/* ---- full pull/merge ---- */
function awSyncAll(manual) {
  if (!awSignedIn() || !awConfigured()) return Promise.resolve(false);
  if (awSyncBusy) { awSyncQueued = true; return Promise.resolve(false); }
  awSyncBusy = true;
  awRefreshIndicator();
  if (manual) setStatus('جارٍ المزامنة…');
  return awRefreshToken()
    .then(function () { return Promise.all([
      awListDocs(awUserRoot() + '/fav_anime'),
      awListDocs(awUserRoot() + '/user_anime'),
      awListDocs(awUserRoot() + '/continue_watching'),
      awListDocs(awUserRoot() + '/episodes_watched')
    ]); })
    .then(function (res) {
      awMergeLibrary(res[0], res[1]);
      awMergeCW(res[2]);
      awMergeWatched(res[3]);
      awLastSyncAt = Date.now();
      if (view === 'home') refreshHomeLocal();
      if (manual) setStatus('تمت المزامنة ✓');
      return true;
    })
    .catch(function (e) {
      setStatus('تعذرت المزامنة: ' + e.message);
      return false;
    })
    .then(function (ok) {
      awSyncBusy = false;
      awRefreshIndicator();
      if (awSyncQueued) { awSyncQueued = false; return awSyncAll(false); }
      return ok;
    });
}
function awRemoteAnimeId(doc, fav) {
  var ref = fav ? (doc.anime_doc_id || doc.doc_ref) : doc.doc_ref;
  if (typeof ref === 'string' && ref.indexOf('/') !== -1)
    return decodeURIComponent(ref.split('/').pop());
  if (doc.anime_id) return String(doc.anime_id);
  return doc._id;
}
function awMergeLibrary(favDocs, listDocs) {
  var meta = awMeta();
  /* favorites */
  var remoteFav = {};
  favDocs.forEach(function (d) {
    var id = awRemoteAnimeId(d, true);
    if (id) remoteFav[String(id)] = d;
  });
  var favs = getFavs(), favById = {};
  favs.forEach(function (f) { favById[String(f._id)] = f; });
  Object.keys(remoteFav).forEach(function (id) {
    var d = remoteFav[id], m = (meta.fav || {})[id];
    var local = favById[id];
    var localU = local ? (local.updatedAt || (m && m.u) || 0) : ((m && m.deleted) ? m.u : 0);
    var res = awResolve(localU, awTs(d.date), m, true);
    if (res === 'upload') {
      if (local) awPushFav(local, true);
      else awPushFav(awItemFromRemote(d, id), false);
    } else if (!local) {
      favs.push(awItemFromRemote(d, id));
      favById[id] = favs[favs.length - 1];
      awAck('fav', id);
    } else awAck('fav', id);
  });
  favs = favs.filter(function (f) {
    var id = String(f._id);
    if (remoteFav[id]) return true;
    var m = (meta.fav || {})[id];
    var res = awResolve(f.updatedAt || (m && m.u) || 0, 0, m, false);
    if (res === 'deleteLocal') return false;
    awPushFav(f, true);
    return true;
  });
  storeSet('aw_fav', favs.slice(0, 100));
  /* watch later = user_anime type pin */
  var remoteLater = {};
  listDocs.forEach(function (d) {
    if (d.type === 'pin' || d.type === 'pinned') {
      var id = awRemoteAnimeId(d, false);
      if (id) remoteLater[String(id)] = d;
    }
  });
  var later = getLater(), laterById = {};
  later.forEach(function (f) { laterById[String(f._id)] = f; });
  Object.keys(remoteLater).forEach(function (id) {
    var d = remoteLater[id], m = (meta.later || {})[id];
    var local = laterById[id];
    var localU = local ? (local.updatedAt || (m && m.u) || 0) : ((m && m.deleted) ? m.u : 0);
    var res = awResolve(localU, awTs(d.date), m, true);
    if (res === 'upload') {
      if (local) awPushLater(local, true);
      else awPushLater(awItemFromRemote(d, id), false);
    } else if (!local) {
      later.push(awItemFromRemote(d, id));
      laterById[id] = later[later.length - 1];
      awAck('later', id);
    } else awAck('later', id);
  });
  later = later.filter(function (f) {
    var id = String(f._id);
    if (remoteLater[id]) return true;
    var m = (meta.later || {})[id];
    var res = awResolve(f.updatedAt || (m && m.u) || 0, 0, m, false);
    if (res === 'deleteLocal') return false;
    awPushLater(f, true);
    return true;
  });
  storeSet('aw_later', later.slice(0, 100));
}
function awMergeCW(docs) {
  var meta = awMeta();
  var remote = {};
  docs.forEach(function (d) {
    var id = String(d.anime_id || d._id);
    if (id) remote[id] = d;
  });
  var list = getCW(), byId = {};
  list.forEach(function (e) { byId[String(e.animeId)] = e; });
  Object.keys(remote).forEach(function (id) {
    var d = remote[id], m = (meta.cw || {})[id], local = byId[id];
    var localU = local ? (local.updatedAt || 0) : ((m && m.deleted) ? m.u : 0);
    var res = awResolve(localU, awTs(d.date_updated), m, true);
    if (res === 'upload') {
      if (!local) awPushRemoveCW(id);
      return; /* local newer: next progress push uploads it */
    }
    var pos = d.position || 0, dur = d.duration || 0;
    if (!pos && dur && d.progress) pos = Math.round(dur * d.progress / 100);
    if (!d.episode_id || (dur && pos / dur >= 0.95)) {
      if (local) list = list.filter(function (e) { return String(e.animeId) !== id; });
      awAck('cw', id);
      return;
    }
    var entry = {
      animeId: id,
      title: d.anime_name || (d.animewitcher_item || {}).title || id,
      poster: d.poster || (d.animewitcher_item || {}).posterUrl || '',
      cover: d.banner || (d.animewitcher_item || {}).bannerUrl || '',
      episodeId: String(d.episode_id),
      episodeName: d.episode_name || '',
      position: pos, duration: dur,
      updatedAt: awTs(d.date_updated) || Date.now()
    };
    if (local) list[list.indexOf(local)] = entry;
    else list.push(entry);
    byId[id] = entry;
    awAck('cw', id);
  });
  list = list.filter(function (e) {
    var id = String(e.animeId);
    if (remote[id]) return true;
    var m = (meta.cw || {})[id];
    return awResolve(e.updatedAt || 0, 0, m, false) !== 'deleteLocal';
  });
  list.sort(function (a, b) { return (b.updatedAt || 0) - (a.updatedAt || 0); });
  storeSet('aw_cw', list.slice(0, 30));
}
function awMergeWatched(docs) {
  var all = getWatched();
  docs.forEach(function (d) {
    var id = String(d._id);
    var remoteIds = (d.episodes_watched || []).map(String);
    var localIds = (all[id] || []).map(String);
    var union = localIds.slice();
    remoteIds.forEach(function (x) { if (union.indexOf(x) === -1) union.push(x); });
    all[id] = union;
    /* push local-only ids up (union merge, appendMissingElements) */
    localIds.forEach(function (x) {
      if (remoteIds.indexOf(x) === -1) awPushWatched(id, x, true);
    });
    awAck('watched', id);
  });
  storeSet('aw_watched', all);
}
/* ---- sign in / out ---- */
function awResolveProfile() {
  return awFsFetch(FS + ':runQuery', {
    method: 'POST',
    body: JSON.stringify({ structuredQuery: {
      from: [{ collectionId: 'users' }],
      where: { fieldFilter: { field: { fieldPath: 'uid' }, op: 'EQUAL',
                              value: { stringValue: awSession.uid } } },
      limit: 2
    } })
  }).then(function (rows) {
    var docs = (rows || []).filter(function (r) { return r.document; })
      .map(function (r) { return docHit(r.document); });
    if (docs.length) {
      if (docs[0].banned === true) throw new Error('هذا الحساب موقوف');
      awSession.documentId = docs[0]._id;
      awSession.userName = docs[0].user_name || awSession.userName || '';
      awSaveSession();
      return null;
    }
    /* No profile yet: create users/{uid} like the Flutter app. */
    awSession.documentId = awSession.uid;
    return awSetDoc(awUserRoot(), {
      uid: awSession.uid,
      email: awSession.email || '',
      user_name: awSession.userName || (awSession.email || '').split('@')[0]
    }, 'registration_date').then(function () { awSaveSession(); });
  });
}
function awSignIn(email, password) {
  if (!awConfigured())
    return Promise.reject(new Error('المزامنة غير مفعلة في هذه النسخة'));
  return awIdentity('/accounts:signInWithPassword', {
    email: email.trim(), password: password, returnSecureToken: true
  }).then(function (j) {
    awSession = {
      uid: j.localId, email: j.email || email.trim(),
      displayName: j.displayName || '', userName: '',
      idToken: j.idToken, refreshToken: j.refreshToken,
      expiresAt: Date.now() + (parseInt(j.expiresIn, 10) || 3600) * 1000,
      documentId: ''
    };
    return awIdentity('/accounts:lookup', { idToken: j.idToken });
  }).then(function (j) {
    var user = (j.users || [])[0] || {};
    if (user.emailVerified !== true) {
      awSession = null; awSaveSession();
      throw new Error('البريد غير مؤكد بعد، أكده من التطبيق أولًا');
    }
    awSession.userName = user.displayName || '';
    return awResolveProfile();
  }).then(function () {
    awSaveSession();
    return awSyncAll(false);
  });
}
function awSignOut() {
  awSession = null;
  awSaveSession();
  setStatus('تم تسجيل الخروج، البيانات المحلية كما هي');
}
/* ---- login overlay (on-screen EN keyboard, D-pad) ---- */
var loginState = { field: 0, email: '', password: '', row: 0, col: 0, busy: false, els: [] };
var LOGIN_ROWS = ['1234567890', 'qwertyuiop', 'asdfghjkl', 'zxcvbnm@._-'];
var LOGIN_ACTIONS = ['حذف', 'مسح', 'الخانة التالية', 'تسجيل الدخول', 'إلغاء'];
function loginVisible() { return !$('login-overlay').classList.contains('hidden'); }
function openLogin() {
  if (!awConfigured()) {
    showToast('المزامنة غير مفعلة في هذه النسخة بعد');
    return;
  }
  loginState = { field: 0, email: (awSession && awSession.email) || '',
                 password: '', row: 0, col: 0, busy: false, els: [] };
  var pad = $('login-pad');
  pad.innerHTML = '';
  loginState.els = LOGIN_ROWS.map(function (rowStr) {
    var rowEl = document.createElement('div');
    rowEl.className = 'login-row';
    var els = rowStr.split('').map(function (k) {
      var el = document.createElement('div');
      el.className = 'imp-key';
      el.textContent = k;
      rowEl.appendChild(el);
      return el;
    });
    pad.appendChild(rowEl);
    return els;
  });
  var actRow = document.createElement('div');
  actRow.className = 'login-row';
  loginState.els.push(LOGIN_ACTIONS.map(function (k) {
    var el = document.createElement('div');
    el.className = 'imp-key wide';
    el.textContent = k;
    actRow.appendChild(el);
    return el;
  }));
  pad.appendChild(actRow);
  $('login-overlay').classList.remove('hidden');
  applyLoginFocus();
}
function closeLogin() { $('login-overlay').classList.add('hidden'); }
function applyLoginFocus() {
  $('login-email').textContent = loginState.email || 'البريد الإلكتروني';
  $('login-email').classList.toggle('focused', loginState.field === 0);
  $('login-password').textContent =
    loginState.password ? loginState.password.replace(/./g, '●') : 'كلمة السر';
  $('login-password').classList.toggle('focused', loginState.field === 1);
  loginState.els.forEach(function (rowEls, ri) {
    rowEls.forEach(function (el, ci) {
      el.classList.toggle('focused', ri === loginState.row && ci === loginState.col);
    });
  });
}
function loginKeyRows() {
  return LOGIN_ROWS.map(function (r) { return r.split(''); }).concat([LOGIN_ACTIONS]);
}
function pressLogin() {
  if (loginState.busy) return;
  var k = loginKeyRows()[loginState.row][loginState.col];
  var target = loginState.field === 0 ? 'email' : 'password';
  if (k === 'الخانة التالية') { loginState.field = loginState.field === 0 ? 1 : 0; }
  else if (k === 'حذف') loginState[target] = loginState[target].slice(0, -1);
  else if (k === 'مسح') loginState[target] = '';
  else if (k === 'إلغاء') { closeLogin(); return; }
  else if (k === 'تسجيل الدخول') {
    if (!loginState.email || !loginState.password) {
      $('login-msg').textContent = 'أدخل البريد وكلمة السر';
      return;
    }
    loginState.busy = true;
    $('login-msg').textContent = 'جارٍ تسجيل الدخول…';
    awSignIn(loginState.email, loginState.password).then(function () {
      loginState.busy = false;
      closeLogin();
      showToast('✓ تم تسجيل الدخول والمزامنة');
      if (view === 'stats') buildStatsItems();
      if (view === 'home') refreshHomeLocal();
    }).catch(function (e) {
      loginState.busy = false;
      $('login-msg').textContent = e.message;
    });
    return;
  } else loginState[target] += k;
  applyLoginFocus();
}
function moveLogin(dx, dy) {
  var rows = loginKeyRows();
  if (dy < 0 && loginState.row === 0) {
    loginState.field = Math.max(0, loginState.field - 1);
  } else {
    loginState.row = Math.max(0, Math.min(rows.length - 1, loginState.row + dy));
    loginState.col = Math.max(0, Math.min(rows[loginState.row].length - 1,
                                          loginState.col + dx));
  }
  applyLoginFocus();
}
function awInitSync() {
  awRefreshIndicator();
  if (awSignedIn() && awConfigured()) {
    /* Refresh profile id if an old session lacks it, then pull/merge. */
    var ready = awSession.documentId ? Promise.resolve() : awResolveProfile();
    ready.then(function () { return awSyncAll(false); })
         .catch(function () { setStatus('تعذرت المزامنة عند الفتح'); });
  }
}

/* ---------- screensaver ---------- */
var idleTimer = null, saverTimer = null, saverOn = false, saverIdx = 0, saverFront = 'a';
function resetIdle() {
  clearTimeout(idleTimer);
  var mins = setting('saver', 5);
  if (!mins || saverOn) return;
  if (view !== 'home' && view !== 'details') return;
  idleTimer = setTimeout(startScreensaver, mins * 60000);
}
function saverItems() {
  var favs = getFavs();
  if (favs.length) return favs;
  var row = homeRows.filter(function (r) { return r.title === 'الأعلى تقييمًا'; })[0];
  return row ? row.items.filter(function (i) { return !i._viewAll; }) : [];
}
function startScreensaver() {
  if (view !== 'home' && view !== 'details') return;
  var items = saverItems();
  if (!items.length) return;
  saverOn = true;
  saverIdx = Math.floor(Math.random() * items.length);
  $('screensaver').classList.remove('hidden');
  showSaverSlide(items);
  saverTimer = setInterval(function () {
    saverIdx = (saverIdx + 1) % items.length;
    showSaverSlide(items);
  }, 8000);
}
function showSaverSlide(items) {
  var item = items[saverIdx % items.length];
  var url = backdropOf(item) || posterOf(item);
  var d = new Date();
  $('saver-clock').textContent =
    (d.getHours() < 10 ? '0' : '') + d.getHours() + ':' +
    (d.getMinutes() < 10 ? '0' : '') + d.getMinutes();
  if (!url) { $('saver-title').textContent = titleOf(item); return; }
  var pre = new Image();
  pre.onload = function () {
    if (!saverOn) return;
    var back = saverFront === 'a' ? 'b' : 'a';
    var backEl = $('saver-img-' + back), frontEl = $('saver-img-' + saverFront);
    backEl.src = url;
    backEl.classList.add('on');
    frontEl.classList.remove('on');
    saverFront = back;
    $('saver-title').textContent = titleOf(item);
  };
  pre.src = url;
}
function stopScreensaver() {
  saverOn = false;
  clearInterval(saverTimer);
  $('screensaver').classList.add('hidden');
  resetIdle();
}
function goHomeFavorites() {
  searchReturn = false;
  show('home');
  refreshHomeLocal();
  for (var i = 0; i < homeRows.length; i++) {
    if (homeRows[i].kind === 'fav') {
      focus = { row: i, zone: 'rows' };
      applyHomeFocus(true);
      return;
    }
  }
  showToast('لا توجد عناصر في المفضلة بعد');
}

/* ---------- remote keys ---------- */
var KEY = { LEFT: 37, UP: 38, RIGHT: 39, DOWN: 40, ENTER: 13,
            BACK: 10009, PLAY: 415, PAUSE: 19, PLAYPAUSE: 10252,
            FF: 417, RW: 412, STOP: 413, GREEN: 404, RED: 403,
            YELLOW: 405, BLUE: 406, CHUP: 427, CHDOWN: 428 };
function registerKeys() {
  ['MediaPlay', 'MediaPause', 'MediaPlayPause', 'MediaFastForward',
   'MediaRewind', 'MediaStop', 'ColorF0Red', 'ColorF1Green',
   'ColorF2Yellow', 'ColorF3Blue',
   'ChannelUp', 'ChannelDown',
   /* Number keys for chapter jump in the player. */
   '0', '1', '2', '3', '4', '5', '6', '7', '8', '9'].forEach(function (k) {
    try { tizen.tvinputdevice.registerKey(k); }
    catch (e) { /* unsupported key / desktop browser preview */ }
  });
}
document.addEventListener('keydown', function (e) {
  var k = e.keyCode;
  if (saverOn) { stopScreensaver(); e.preventDefault(); return; }
  resetIdle();
  if ([KEY.LEFT, KEY.RIGHT, KEY.UP, KEY.DOWN, KEY.ENTER].indexOf(k) !== -1) navClick();
  if (player.marathonPrompt) {
    if (k === KEY.LEFT || k === KEY.RIGHT)
      player.marathonFocus = player.marathonFocus === 0 ? 1 : 0;
    else if (k === KEY.ENTER) {
      var cont = player.marathonFocus === 0;
      hideMarathonPrompt();
      if (cont) gotoEpisode(1);
      else { player.marathonCount = 0; stopPlayer(); show('details'); buildEpisodes(); }
    } else if (k === KEY.BACK) {
      hideMarathonPrompt();
      player.marathonCount = 0;
      stopPlayer(); show('details'); buildEpisodes();
    }
    applyMarathonFocus();
    e.preventDefault();
    return;
  }
  if (loginVisible()) {
    if (k === KEY.BACK) closeLogin();
    else if (k === KEY.LEFT) moveLogin(-1, 0);  /* login rows are LTR */
    else if (k === KEY.RIGHT) moveLogin(1, 0);
    else if (k === KEY.DOWN) moveLogin(0, 1);
    else if (k === KEY.UP) moveLogin(0, -1);
    else if (k === KEY.ENTER) pressLogin();
    e.preventDefault();
    return;
  }
  if (pinVisible()) {
    if (k === KEY.BACK) closePin();
    else if (k === KEY.LEFT) pinState.focus = Math.max(0, pinState.focus - 1);
    else if (k === KEY.RIGHT) pinState.focus = Math.min(11, pinState.focus + 1);
    else if (k === KEY.DOWN) pinState.focus = Math.min(11, pinState.focus + 3);
    else if (k === KEY.UP) pinState.focus = Math.max(0, pinState.focus - 3);
    else if (k === KEY.ENTER) pressPin();
    applyPinFocus();
    e.preventDefault();
    return;
  }
  if (importVisible()) {
    if (k === KEY.BACK) $('import-overlay').classList.add('hidden');
    else if (k === KEY.LEFT) importState.focus = Math.max(0, importState.focus - 1);
    else if (k === KEY.RIGHT) importState.focus = Math.min(IMP_KEYS.length - 1, importState.focus + 1);
    else if (k === KEY.DOWN) importState.focus = Math.min(IMP_KEYS.length - 1, importState.focus + 10);
    else if (k === KEY.UP) importState.focus = Math.max(0, importState.focus - 10);
    else if (k === KEY.ENTER) pressImport();
    applyImportFocus();
    e.preventDefault();
    return;
  }
  if (toastVisible() && (k === KEY.ENTER || k === KEY.BACK)) {
    hideToast();
    e.preventDefault();
    return;
  }
  /* Colored-button shortcuts. Context actions win where they exist:
     Red deletes CW / toggles watched / deletes search history;
     Green skips intro in player. Everywhere else they navigate. */
  var redContext =
    (view === 'home' && homeRows[focus.row] && homeRows[focus.row].kind === 'cw') ||
    (view === 'details' && detailsZone === 'eps') ||
    (view === 'search' && search.zone === 'history');
  if (k === KEY.YELLOW && view !== 'search') {
    if (view === 'player') { player.marathonCount = 0; stopPlayer(); }
    searchReturn = false;
    openSearch();
    e.preventDefault();
    return;
  }
  if (k === KEY.BLUE && view !== 'stats') {
    if (view === 'player') { player.marathonCount = 0; stopPlayer(); }
    openStats();
    e.preventDefault();
    return;
  }
  if (k === KEY.GREEN && view !== 'player') {
    searchReturn = false;
    openRandom();
    e.preventDefault();
    return;
  }
  if (k === KEY.RED && !redContext && view !== 'player') {
    goHomeFavorites();
    e.preventDefault();
    return;
  }
  if (view === 'player') {
    if (player.autoShown >= 0) {
      /* Any key during countdown cancels autoplay, then acts normally
         only for Back (exit); other keys are consumed by the cancel. */
      player.autoCancelledFor = String(player.ep && player.ep.id);
      hideAutoplay();
      playerFeedback('أُلغي التشغيل التلقائي');
      if (k !== KEY.BACK) { e.preventDefault(); return; }
    }
    if (k === KEY.BACK || k === KEY.STOP) { player.marathonCount = 0; stopPlayer(); show('details'); }
    else if (k >= 48 && k <= 57) seekToPercent(k - 48);
    else if (e.key >= '0' && e.key <= '9' && e.key.length === 1)
      seekToPercent(parseInt(e.key, 10));
    else if (k === KEY.GREEN) skipIntro();
    else if (k === KEY.CHUP) gotoEpisode(1);
    else if (k === KEY.CHDOWN) gotoEpisode(-1);
    else if (k === KEY.DOWN) {
      player.controlsFocus = player.controlsFocus < 0 ? 1 : player.controlsFocus;
      applyPlayerControls(); playerUiShow();
    }
    else if (k === KEY.UP) {
      player.controlsFocus = -1; applyPlayerControls(); playerUiShow();
    }
    else if (player.controlsFocus >= 0 && (k === KEY.LEFT || k === KEY.RIGHT)) {
      /* RTL: visual left = next button */
      player.controlsFocus = Math.max(0, Math.min(PLAYER_BTNS.length - 1,
        player.controlsFocus + (k === KEY.LEFT ? 1 : -1)));
      applyPlayerControls(); playerUiShow();
    }
    else if (k === KEY.ENTER && player.controlsFocus >= 0) activatePlayerBtn();
    else if (k === KEY.ENTER || k === KEY.PLAYPAUSE) togglePlay();
    else if (k === KEY.PLAY) { var av = avplay(); if (av) { av.play(); player.playing = true; } playerUiShow(); }
    else if (k === KEY.PAUSE) { var av2 = avplay(); if (av2) { av2.pause(); player.playing = false; } playerUiShow(); }
    else if (k === KEY.RIGHT || k === KEY.FF) seekBy(10000);
    else if (k === KEY.LEFT || k === KEY.RW) seekBy(-10000);
    else playerUiShow();
    e.preventDefault();
    return;
  }
  if (k === KEY.BACK) {
    if (view === 'servers') show('details');
    else if (view === 'grid') { show('home'); applyHomeFocus(); }
    else if (view === 'details') {
      if (searchReturn) show('search');
      else { show('home'); refreshHomeLocal(); }
    }
    else if (view === 'search') { show('home'); refreshHomeLocal(); }
    else if (view === 'stats') { show('home'); refreshHomeLocal(); }
    else if (window.tizen && tizen.application) tizen.application.getCurrentApplication().exit();
    e.preventDefault();
    return;
  }
  /* RTL: visual left = next item (+1), visual right = previous (-1). */
  if (view === 'home') {
    if (k === KEY.LEFT) moveHome(1, 0);
    else if (k === KEY.RIGHT) moveHome(-1, 0);
    else if (k === KEY.DOWN) moveHome(0, 1);
    else if (k === KEY.UP) moveHome(0, -1);
    else if (k === KEY.RED) removeFocusedCW();
    else if (k === KEY.ENTER) {
      if (focus.zone === 'top') {
        searchReturn = false;
        if (topFocus === 0) openSearch();
        else if (topFocus === 1) openRandom();
        else openStats();
      }
      else if (homeRows.length) {
        var item = focusedItem();
        searchReturn = false;
        if (item && item._viewAll) openGrid(homeRows[focus.row]);
        else if (homeRows[focus.row].kind === 'cw' && !e.repeat) {
          /* Short press opens on keyup; hold 750ms removes the entry. */
          homeLongPressed = false;
          homePendingItem = item;
          clearTimeout(homePressTimer);
          homePressTimer = setTimeout(function () {
            homeLongPressed = true;
            homePendingItem = null;
            removeFocusedCW();
          }, 750);
        }
        else if (!e.repeat) openDetails(item);
      }
    }
  } else if (view === 'search') {
    if (k === KEY.LEFT) moveSearch(1, 0);
    else if (k === KEY.RIGHT) moveSearch(-1, 0);
    else if (k === KEY.DOWN) moveSearch(0, 1);
    else if (k === KEY.UP) moveSearch(0, -1);
    else if (k === KEY.RED && search.zone === 'history') {
      deleteHistoryAt(search.histFocus || 0);
    }
    else if (k === KEY.ENTER) {
      if (search.zone === 'filters') cycleFilter();
      else if (search.zone === 'history') {
        var hist = getSearchHistory();
        if ((search.histFocus || 0) >= hist.length) {
          storeSet('aw_search_hist', []);
          buildSearchHistory();
          search.zone = 'kb';
          applySearchFocus();
        } else {
          search.query = hist[search.histFocus || 0];
          buildSearchHistory();
          search.zone = 'kb';
          applySearchFocus();
          runSearch(true);
        }
      }
      else if (search.zone === 'kb') pressKey(kbRows()[search.kbRow][search.kbCol]);
      else if (search.items.length) {
        saveSearchHistory(search.query);
        searchReturn = true;
        openDetails(search.items[search.focus]);
      }
    }
  } else if (view === 'grid') {
    if (k === KEY.LEFT) moveGrid(1, 0);
    else if (k === KEY.RIGHT) moveGrid(-1, 0);
    else if (k === KEY.DOWN) moveGrid(0, 1);
    else if (k === KEY.UP) moveGrid(0, -1);
    else if (k === KEY.ENTER && grid.items.length) {
      searchReturn = false;
      openDetails(grid.items[grid.focus]);
    }
  } else if (view === 'details') {
    if (k === KEY.LEFT) moveEpisodes(1, 0);
    else if (k === KEY.RIGHT) moveEpisodes(-1, 0);
    else if (k === KEY.DOWN) moveEpisodes(0, 1);
    else if (k === KEY.UP) moveEpisodes(0, -1);
    else if (k === KEY.RED && detailsZone === 'eps' && epDisplay.length) {
      var ep = epDisplay[epFocus];
      markWatched(currentAnime._id, ep.id, !isWatched(currentAnime._id, ep.id));
      buildEpisodes();
    }
    else if (k === KEY.ENTER && detailsZone === 'actions') {
      if (detailsAction === 0) toggleFav(currentAnime);
      else toggleLater(currentAnime);
      refreshFavBtn();
    }
    else if (k === KEY.ENTER && detailsZone === 'similar' && similar.items.length) {
      searchReturn = false;
      openDetails(similar.items[similar.focus]);
    }
    else if (k === KEY.ENTER && detailsZone === 'sort') {
      setSetting('epSortDesc', !epSortDesc());
      epFocus = 0;
      buildEpisodes();
    }
    else if (k === KEY.ENTER && epDisplay.length) openServers(epDisplay[epFocus]);
  } else if (view === 'stats') {
    if (k === KEY.DOWN) { statsFocus = Math.min(statsItems.length - 1, statsFocus + 1); applyStatsFocus(); }
    else if (k === KEY.UP) { statsFocus = Math.max(0, statsFocus - 1); applyStatsFocus(); }
    else if (k === KEY.ENTER && statsItems.length) {
      statsItems[statsFocus].act();
      if (view === 'stats' && !pinVisible() && !importVisible() && !loginVisible()) buildStatsItems();
    }
  } else if (view === 'servers') {
    if (k === KEY.DOWN) { serverFocus = Math.min(servers.length - 1, serverFocus + 1); applyServerFocus(); }
    else if (k === KEY.UP) { serverFocus = Math.max(0, serverFocus - 1); applyServerFocus(); }
    else if (k === KEY.ENTER && servers.length) {
      playServer(servers[serverFocus], focusedEpisode());
    }
  }
  if ([KEY.LEFT, KEY.RIGHT, KEY.UP, KEY.DOWN, KEY.ENTER].indexOf(k) !== -1) e.preventDefault();
});
var searchReturn = false;
function removeFocusedCW() {
  var row = homeRows[focus.row];
  if (!row || row.kind !== 'cw') return;
  var item = row.items[row.col];
  if (!item) return;
  storeSet('aw_cw', getCW().filter(function (e) {
    return !(String(e.animeId) === String(item._id) &&
             String(e.episodeId) === String(item._epId));
  }));
  awTouch('cw', item._id, true);
  awPushRemoveCW(item._id);
  row.items.splice(row.col, 1);
  if (!row.items.length) {
    homeRows.splice(focus.row, 1);
    focus.row = Math.max(0, Math.min(homeRows.length - 1, focus.row));
  } else {
    row.col = Math.max(0, Math.min(row.items.length - 1, row.col));
  }
  buildHomeKeepFocus();
}
function buildHomeKeepFocus() {
  var r = focus.row, cols = homeRows.map(function (row) { return row.col; });
  buildHome();
  focus.row = Math.max(0, Math.min(homeRows.length - 1, r));
  homeRows.forEach(function (row, i) {
    row.col = Math.max(0, Math.min(row.items.length - 1, cols[i] || 0));
  });
  applyHomeFocus(true);
}
/* Refresh CW/favorites rows from localStorage when returning home,
   without refetching the catalog. */
function refreshHomeLocal() {
  var cw = { title: 'استكمل المشاهدة', items: cwRowItems(), kind: 'cw', col: 0 };
  var fav = { title: 'المفضلة', items: getFavs(), kind: 'fav', col: 0 };
  var later = { title: 'المشاهدة لاحقًا', items: getLater(), kind: 'later', col: 0 };
  homeRows = homeRows.filter(function (r) {
    return r.kind !== 'cw' && r.kind !== 'fav' && r.kind !== 'later';
  });
  if (later.items.length) homeRows.unshift(later);
  if (fav.items.length) homeRows.unshift(fav);
  if (cw.items.length) homeRows.unshift(cw);
  buildHomeKeepFocus();
}
/* Long-press OK on a Continue Watching card removes it. */
var homePressTimer = null, homeLongPressed = false, homePendingItem = null;
document.addEventListener('keyup', function (e) {
  if (e.keyCode === KEY.ENTER) {
    clearTimeout(homePressTimer);
    if (homePendingItem && !homeLongPressed && view === 'home')
      openDetails(homePendingItem);
    homePendingItem = null;
    homeLongPressed = false;
  }
});

applyTheme();
registerKeys();
loadHome();
awInitSync();
