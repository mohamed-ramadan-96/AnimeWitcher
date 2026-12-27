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
  if (isFav(item._id)) favs = favs.filter(function (f) { return String(f._id) !== String(item._id); });
  else favs.unshift({ _id: item._id, name: titleOf(item), poster_uri: posterOf(item),
                      cover_uri: backdropOf(item), type: item.type || '' });
  storeSet('aw_fav', favs.slice(0, 100));
  return isFav(item._id);
}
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
function prefIndex(list) {
  var pref = storeGet('aw_pref', null);
  if (!pref || !list.length) return 0;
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
  return hit.poster_uri || p.medium || p.large || hit.cover_uri || '';
}
function backdropOf(hit) {
  if (!hit) return '';
  var p = hit.poster || {};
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
  ['home', 'search', 'details', 'servers', 'player', 'grid'].forEach(function (v) {
    $('view-' + v).classList.toggle('hidden', v !== name);
  });
  $('topbar').style.display = name === 'player' ? 'none' : '';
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
var focus = { row: 0, zone: 'rows' };  /* zone: rows | searchBtn */
var heroTimer = null, heroFront = 'a', heroUrl = '';

function catalogQuery(offset, limit) {
  return runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details']
      .map(function (f) { return { fieldPath: f }; }) },
    orderBy: [{ field: { fieldPath: 'details.mal_rank' }, direction: 'ASCENDING' }],
    offset: offset, limit: limit
  });
}
function moviesQuery(limit) {
  return runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details']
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
      }).filter(function (i) { return i._id; });
    });
}
function genreQuery(tag, limit) {
  /* No composite index for tags+mal_rank; fetch a page and sort locally. */
  return runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details']
      .map(function (f) { return { fieldPath: f }; }) },
    where: { fieldFilter: { field: { fieldPath: 'tags' }, op: 'ARRAY_CONTAINS',
             value: { stringValue: tag } } },
    limit: 100
  }).then(function (items) {
    items.sort(function (a, b) {
      var ra = (a.details && a.details.mal_rank) || 99999;
      var rb = (b.details && b.details.mal_rank) || 99999;
      return ra - rb;
    });
    return items.slice(0, limit);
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
               orEmpty(genreQuery('دراما', 24)), orEmpty(genreQuery('مغامرات', 24))])
    .then(function (res) {
      homeRows = [
        { title: 'استكمل المشاهدة', items: cwRowItems(), kind: 'cw' },
        { title: 'المفضلة', items: getFavs(), kind: 'fav' },
        { title: 'آخر الحلقات', items: res[0], viewAll: true },
        { title: 'الأعلى تقييمًا', items: res[1], viewAll: true },
        { title: 'أفلام', items: res[2], viewAll: true },
        { title: 'أكشن', items: res[4], viewAll: true },
        { title: 'كوميدي', items: res[5], viewAll: true },
        { title: 'دراما', items: res[6], viewAll: true },
        { title: 'مغامرات', items: res[7], viewAll: true },
        { title: 'المزيد من الأعلى تقييمًا', items: res[3], viewAll: true }
      ].filter(function (r) { return r.items.length; })
       .map(function (r) {
         r.col = 0;
         if (r.viewAll) r.items = r.items.concat([{ _viewAll: true, _rowTitle: r.title }]);
         return r;
       });
      $('home-loading').classList.add('hidden');
      buildHome();
      hideSplash();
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
  $('search-btn').classList.toggle('focused', focus.zone === 'searchBtn');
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
  if (focus.zone === 'searchBtn') {
    if (dy > 0) { focus.zone = 'rows'; applyHomeFocus(); }
    return;
  }
  if (dy < 0 && focus.row === 0) { focus.zone = 'searchBtn'; applyHomeFocus(); return; }
  focus.row = Math.max(0, Math.min(homeRows.length - 1, focus.row + dy));
  var row = homeRows[focus.row];
  row.col = Math.max(0, Math.min(row.items.length - 1, row.col + dx));
  applyHomeFocus();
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
               items: [], focus: 0, timer: null, seq: 0 };
var SEARCH_COLS = 5;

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
  applySearchFocus();
}
function buildKeyboard() {
  var wrap = $('keyboard');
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
  applySearchFocus();
  clearTimeout(search.timer);
  search.timer = setTimeout(function () { runSearch(false); }, 450);
}
function runSearch(jumpToResults) {
  var q = search.query.trim();
  var seq = ++search.seq;
  if (!q) {
    search.items = []; search.cardEls = [];
    $('search-grid').innerHTML = '';
    $('search-msg').textContent = 'اكتب اسم الأنمي';
    applySearchFocus();
    return;
  }
  $('search-msg').textContent = 'جارٍ البحث…';
  algoliaQuery('series',
    'query=' + encodeURIComponent(q) + '&hitsPerPage=40&page=0' +
    '&attributesToHighlight=[]' +
    '&attributesToRetrieve=' + encodeURIComponent(
      '["name","english_title","poster_uri","cover_uri","poster","type","details","story"]'))
    .then(function (hits) {
      if (seq !== search.seq) return;  /* stale response */
      search.items = hits.map(function (h) {
        h._id = h.objectID || h._id || '';
        return h;
      }).filter(function (i) { return i._id; });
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
  if (search.zone === 'kb') {
    var rows = kbRows();
    if (dx > 0 && search.kbCol >= rows[search.kbRow].length - 1 && search.items.length) {
      search.zone = 'results';  /* visual left edge -> results grid */
    } else {
      /* RTL keyboard: visual left = next key */
      search.kbCol += dx;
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
var detailsZone = 'eps';  /* eps | fav */
var pendingResumeAt = 0;
var pendingEpisodeId = '';
var EP_COLS = 6, EP_ROW_H = 136;

function refreshFavBtn() {
  var on = currentAnime && isFav(currentAnime._id);
  $('fav-btn').textContent = on ? '★ في المفضلة' : 'أضف للمفضلة';
  $('fav-btn').classList.toggle('on', !!on);
  $('fav-btn').classList.toggle('focused', detailsZone === 'fav');
}
function openDetails(item) {
  detailsZone = 'eps';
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
    })
    .catch(function () { /* header from card data is enough */ });
  loadEpisodes(item._id);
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
    for (var i = 0; i < episodes.length; i++) {
      if (String(episodes[i].id) === want) {
        epFocus = i;
        applyEpisodeFocus();
        openServers(episodes[i]);
        break;
      }
    }
  }
}
function buildEpisodes() {
  var wrap = $('episodes');
  wrap.innerHTML = '';
  epEls = episodes.slice(0, 600).map(function (ep) {
    var el = document.createElement('div');
    el.className = 'ep';
    var n = document.createElement('div');
    n.className = 'n';
    n.textContent = ep.label;
    el.appendChild(n);
    var nm = document.createElement('div');
    nm.className = 'nm';
    nm.textContent = (ep.name && ep.name !== ep.label) ? ep.name : '';
    el.appendChild(nm);
    wrap.appendChild(el);
    return el;
  });
  if (!episodes.length) wrap.innerHTML = '<div class="msg">لا توجد حلقات</div>';
  $('episodes-title').textContent =
    'الحلقات' + (episodes.length ? ' (' + episodes.length + ')' : '');
  applyEpisodeFocus();
}
function applyEpisodeFocus() {
  epEls.forEach(function (el, i) {
    el.classList.toggle('focused', detailsZone === 'eps' && i === epFocus);
  });
  refreshFavBtn();
  var row = Math.floor(epFocus / EP_COLS);
  $('episodes').style.transform =
    'translate3d(0,' + (-Math.max(0, row - 1) * EP_ROW_H) + 'px,0)';
}
function moveEpisodes(dx, dy) {
  if (detailsZone === 'fav') {
    if (dy > 0) { detailsZone = 'eps'; applyEpisodeFocus(); }
    return;
  }
  if (dy < 0 && epFocus < EP_COLS) { detailsZone = 'fav'; applyEpisodeFocus(); return; }
  if (!episodes.length) return;
  epFocus = Math.max(0, Math.min(episodes.length - 1, epFocus + dx + dy * EP_COLS));
  applyEpisodeFocus();
}

/* ---------- servers ---------- */
var servers = [], serverFocus = 0, serverEls = [];
function serverRecord(s) {
  return {
    name: s.name || '', link: s.link || '', quality: s.quality || '',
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
    el.innerHTML = esc(s.name) + ' <span class="q">' + esc(s.quality) + '</span>';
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
    'translate3d(0,' + (-Math.max(0, serverFocus - 5) * 104) + 'px,0)';
}

/* ---------- stream resolution ---------- */
function isDirectMedia(url) {
  return /\.(m3u8|mp4|mkv|webm|m4v|mov|ts)(\?|#|$)/i.test(url) ||
         url.indexOf('/api/file/') !== -1;
}
function resolveStream(server) {
  var link = server.link;
  if (server.direct || isDirectMedia(link)) return Promise.resolve(link);
  var pd = link.match(/pixeldrain\.(?:com|net)\/(?:u|api\/file)\/([A-Za-z0-9_-]+)/i);
  if (pd) return Promise.resolve('https://pixeldrain.com/api/file/' + pd[1]);
  if (/mediafire\.com\/(file|file_premium|download)\//i.test(link)) {
    return fetch(link).then(function (r) { return r.text(); }).then(function (html) {
      var m = html.match(/href="(https?:\/\/download[^"]+)"/i) ||
              html.match(/"(https?:\/\/[^"]*mediafireusercontent\.com[^"]*)"/i);
      if (!m) throw new Error('لم يتم العثور على رابط MediaFire المباشر');
      return m[1].replace(/&amp;/g, '&');
    });
  }
  if (/streamtape|strtape/i.test(link)) {
    return fetch(link).then(function (r) { return r.text(); }).then(function (html) {
      var m = html.match(/get_video\?[^"' ]+/i);
      if (!m) throw new Error('لم يتم العثور على رابط Streamtape');
      return 'https://streamtape.com/' + m[0].replace(/&amp;/g, '&');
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
function goFileToken() {
  if (goFileTokenCache.token && Date.now() < goFileTokenCache.expires)
    return Promise.resolve(goFileTokenCache.token);
  return fetchJson('https://api.gofile.io/accounts', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}'
  }).then(function (res) {
    var token = res && res.data && res.data.token;
    if (!token) throw new Error('تعذر إنشاء جلسة GoFile، اختر سيرفرًا آخر');
    goFileTokenCache = { token: token, expires: Date.now() + 5 * 60 * 1000 };
    return token;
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
function resolveGoFile(link) {
  var m = link.match(/gofile\.io\/(?:d|c|f)\/([A-Za-z0-9_-]+)/i) ||
          link.match(/gofile\.io\/([A-Za-z0-9_-]+)\/?$/i);
  if (/\.gofile\.io\/download\//i.test(link)) return Promise.resolve(link);
  if (!m) return Promise.reject(new Error('رابط GoFile غير مفهوم، اختر سيرفرًا آخر'));
  var contentId = m[1];
  return goFileToken().then(function (token) {
    player.goFileCookie = 'accountToken=' + token;
    return goFileContents(contentId, token, 'ar').then(function (res) {
      if (res.http === 401) {
        goFileTokenCache = { token: '', expires: 0 };
        return goFileToken().then(function (t2) {
          player.goFileCookie = 'accountToken=' + t2;
          return goFileContents(contentId, t2, 'ar');
        });
      }
      if (res.status === 'error-notPremium' || res.status === 'error-wt')
        return goFileContents(contentId, token, 'en-US');
      return res;
    });
  }).then(function (res) {
    if (res.status === 'error-notFound')
      throw new Error('ملف GoFile غير موجود أو تم حذفه، اختر سيرفرًا آخر');
    if (res.status === 'error-rateLimit')
      throw new Error('GoFile يقيّد الطلبات مؤقتًا، انتظر قليلًا أو اختر سيرفرًا آخر');
    if (!res.data || res.data.canAccess === false)
      throw new Error('رفض GoFile التحقق من الجلسة، اختر سيرفرًا آخر');
    var children = [];
    var data = res.data;
    if (data.type === 'file' || goFileDirect(data)) children = [data];
    else if (data.children) {
      children = Array.isArray(data.children) ? data.children
        : Object.keys(data.children).map(function (k) { return data.children[k]; });
    }
    for (var i = 0; i < children.length; i++) {
      var direct = goFileDirect(children[i]);
      if (direct && isDirectMedia(direct) &&
          !/\.(zip|rar|7z)(\?|$)/i.test(children[i].name || direct))
        return direct;
    }
    throw new Error('لم يتم العثور على فيديو في GoFile، اختر سيرفرًا آخر');
  });
}

/* ---------- AVPlay ---------- */
var player = { duration: 0, position: 0, playing: false, uiTimer: null,
               ep: null, resumeAt: 0, lastSave: 0, goFileCookie: '',
               controlsFocus: -1, feedbackTimer: null };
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
  if (ratio > 0.02 && ratio < 0.95) {
    list.unshift({ animeId: currentAnime._id, title: titleOf(currentAnime),
      poster: posterOf(currentAnime), cover: backdropOf(currentAnime),
      episodeId: player.ep.id, episodeName: player.ep.label,
      position: player.position, duration: player.duration,
      updatedAt: Date.now() });
  }
  storeSet('aw_cw', list.slice(0, 30));
}
function playServer(server, ep) {
  var epLabel = ep ? ep.label : '';
  player.ep = ep || null;
  player.resumeAt = pendingResumeAt || 0;
  pendingResumeAt = 0;
  player.controlsFocus = -1;
  applyPlayerControls();
  savePref(server);
  show('player');
  $('player-title').textContent = titleOf(currentAnime) + ' — ' + epLabel;
  playerMsg('جارٍ تجهيز التشغيل…');
  playerUiShow();
  resolveStream(server).then(function (url) {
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
        if (player.duration && player.duration - ms < 60000 && hasNextEpisode())
          playerUiShow();
      },
      onstreamcompleted: function () { saveProgress(); stopPlayer(); show('details'); },
      onerror: function (err) { playerMsg('خطأ في التشغيل: ' + err); }
    });
    if (player.goFileCookie) {
      try { av.setStreamingProperty('COOKIE', player.goFileCookie); } catch (e) {}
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
      playerMsg('');
    }, function (err) { playerMsg('تعذر تجهيز الفيديو: ' + err); });
  }).catch(function (e) { playerMsg(e.message); });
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
  epFocus = idx;
  applyEpisodeFocus();
  pendingResumeAt = 0;
  openServers(episodes[idx], true);  /* auto-pick preferred quality/server */
}
var PLAYER_BTNS = ['pbtn-prev', 'pbtn-skip', 'pbtn-next'];
function applyPlayerControls() {
  PLAYER_BTNS.forEach(function (id, i) {
    $(id).classList.toggle('focused', i === player.controlsFocus);
  });
}
function activatePlayerBtn() {
  if (player.controlsFocus === 0) gotoEpisode(-1);
  else if (player.controlsFocus === 1) skipIntro();
  else if (player.controlsFocus === 2) gotoEpisode(1);
}

/* ---------- remote keys ---------- */
var KEY = { LEFT: 37, UP: 38, RIGHT: 39, DOWN: 40, ENTER: 13,
            BACK: 10009, PLAY: 415, PAUSE: 19, PLAYPAUSE: 10252,
            FF: 417, RW: 412, STOP: 413, GREEN: 404, RED: 403,
            CHUP: 427, CHDOWN: 428 };
function registerKeys() {
  try {
    ['MediaPlay', 'MediaPause', 'MediaPlayPause', 'MediaFastForward',
     'MediaRewind', 'MediaStop', 'ColorF0Red', 'ColorF1Green',
     'ChannelUp', 'ChannelDown'].forEach(function (k) {
      tizen.tvinputdevice.registerKey(k);
    });
  } catch (e) { /* desktop browser preview */ }
}
document.addEventListener('keydown', function (e) {
  var k = e.keyCode;
  if (view === 'player') {
    if (k === KEY.BACK || k === KEY.STOP) { stopPlayer(); show('details'); }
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
      player.controlsFocus = Math.max(0, Math.min(2,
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
      if (focus.zone === 'searchBtn') { searchReturn = false; openSearch(); }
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
    else if (k === KEY.ENTER) {
      if (search.zone === 'kb') pressKey(kbRows()[search.kbRow][search.kbCol]);
      else if (search.items.length) {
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
    else if (k === KEY.ENTER && detailsZone === 'fav') {
      toggleFav(currentAnime);
      refreshFavBtn();
    }
    else if (k === KEY.ENTER && episodes.length) openServers(episodes[epFocus]);
  } else if (view === 'servers') {
    if (k === KEY.DOWN) { serverFocus = Math.min(servers.length - 1, serverFocus + 1); applyServerFocus(); }
    else if (k === KEY.UP) { serverFocus = Math.max(0, serverFocus - 1); applyServerFocus(); }
    else if (k === KEY.ENTER && servers.length) {
      playServer(servers[serverFocus], episodes[epFocus] || null);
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
  homeRows = homeRows.filter(function (r) { return r.kind !== 'cw' && r.kind !== 'fav'; });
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

registerKeys();
loadHome();
