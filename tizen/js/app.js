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
  ['home', 'search', 'details', 'servers', 'player'].forEach(function (v) {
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
  card.className = 'card';
  var box = document.createElement('div');
  box.className = 'poster';
  box.appendChild(posterImg(posterOf(item), eager));
  var ring = document.createElement('div');
  ring.className = 'ring';
  box.appendChild(ring);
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
function orEmpty(p) { return p.catch(function () { return []; }); }
function loadHome() {
  show('home');
  $('home-loading').classList.remove('hidden');
  Promise.all([orEmpty(latestEpisodesQuery(24)), catalogQuery(0, 24),
               orEmpty(moviesQuery(24)), catalogQuery(24, 24)])
    .then(function (res) {
      homeRows = [
        { title: 'آخر الحلقات', items: res[0] },
        { title: 'الأعلى تقييمًا', items: res[1] },
        { title: 'أفلام', items: res[2] },
        { title: 'المزيد من الأعلى تقييمًا', items: res[3] }
      ].filter(function (r) { return r.items.length; })
       .map(function (r) { r.col = 0; return r; });
      $('home-loading').classList.add('hidden');
      buildHome();
    })
    .catch(function (e) {
      $('home-loading').textContent = 'تعذر تحميل الكتالوج: ' + e.message;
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
  letters.push(['مسافة', 'حذف', 'مسح', search.lang === 'ar' ? 'EN' : 'عربي', 'بحث']);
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
function pressKey(k) {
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
var pendingEpisodeId = '';
var EP_COLS = 6, EP_ROW_H = 136;

function openDetails(item) {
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
  $('details-loading').classList.remove('hidden');
  $('details-loading').textContent = 'جارٍ تحميل الحلقات…';
  getDoc('anime_list/' + encodeURIComponent(item._id))
    .then(function (doc) {
      if (!doc || view !== 'details') return;
      currentAnime = doc;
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
    el.classList.toggle('focused', i === epFocus);
  });
  var row = Math.floor(epFocus / EP_COLS);
  $('episodes').style.transform =
    'translate3d(0,' + (-Math.max(0, row - 1) * EP_ROW_H) + 'px,0)';
}
function moveEpisodes(dx, dy) {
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
function openServers(ep) {
  show('servers');
  $('servers-title').textContent = titleOf(currentAnime) + ' — ' + ep.label +
    (ep.name && ep.name !== ep.label ? ' • ' + ep.name : '');
  $('servers').innerHTML = '';
  serverEls = [];
  $('servers-loading').classList.remove('hidden');
  $('servers-loading').textContent = 'جارٍ تحميل السيرفرات…';
  var base = 'anime_list/' + encodeURIComponent(currentAnime._id) +
             '/episodes/' + encodeURIComponent(ep.id);
  getDoc(base + '/servers2/all_servers')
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
      servers = list.filter(function (s) { return s.visible && s.name && s.link; });
      serverFocus = 0;
      $('servers-loading').classList.add('hidden');
      buildServers();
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
  if (/gofile\.io/i.test(link)) {
    return Promise.reject(new Error('سيرفر GoFile غير مدعوم بعد في نسخة التلفاز'));
  }
  return Promise.reject(new Error('سيرفر غير مدعوم بعد: ' + server.name));
}

/* ---------- AVPlay ---------- */
var player = { duration: 0, position: 0, playing: false, uiTimer: null };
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
function playServer(server, epLabel) {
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
      },
      onstreamcompleted: function () { stopPlayer(); show('details'); },
      onerror: function (err) { playerMsg('خطأ في التشغيل: ' + err); }
    });
    av.prepareAsync(function () {
      player.duration = av.getDuration();
      av.play();
      player.playing = true;
      playerMsg('');
    }, function (err) { playerMsg('تعذر تجهيز الفيديو: ' + err); });
  }).catch(function (e) { playerMsg(e.message); });
}
function stopPlayer() {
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
  playerUiShow();
}

/* ---------- remote keys ---------- */
var KEY = { LEFT: 37, UP: 38, RIGHT: 39, DOWN: 40, ENTER: 13,
            BACK: 10009, PLAY: 415, PAUSE: 19, PLAYPAUSE: 10252,
            FF: 417, RW: 412, STOP: 413 };
function registerKeys() {
  try {
    ['MediaPlay', 'MediaPause', 'MediaPlayPause', 'MediaFastForward',
     'MediaRewind', 'MediaStop'].forEach(function (k) {
      tizen.tvinputdevice.registerKey(k);
    });
  } catch (e) { /* desktop browser preview */ }
}
document.addEventListener('keydown', function (e) {
  var k = e.keyCode;
  if (view === 'player') {
    if (k === KEY.BACK || k === KEY.STOP) { stopPlayer(); show('details'); }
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
    else if (view === 'details') show(searchReturn ? 'search' : 'home');
    else if (view === 'search') { show('home'); }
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
    else if (k === KEY.ENTER) {
      if (focus.zone === 'searchBtn') { searchReturn = false; openSearch(); }
      else if (homeRows.length) { searchReturn = false; openDetails(focusedItem()); }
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
  } else if (view === 'details') {
    if (k === KEY.LEFT) moveEpisodes(1, 0);
    else if (k === KEY.RIGHT) moveEpisodes(-1, 0);
    else if (k === KEY.DOWN) moveEpisodes(0, 1);
    else if (k === KEY.UP) moveEpisodes(0, -1);
    else if (k === KEY.ENTER && episodes.length) openServers(episodes[epFocus]);
  } else if (view === 'servers') {
    if (k === KEY.DOWN) { serverFocus = Math.min(servers.length - 1, serverFocus + 1); applyServerFocus(); }
    else if (k === KEY.UP) { serverFocus = Math.max(0, serverFocus - 1); applyServerFocus(); }
    else if (k === KEY.ENTER && servers.length) {
      playServer(servers[serverFocus], episodes[epFocus] ? episodes[epFocus].label : '');
    }
  }
  if ([KEY.LEFT, KEY.RIGHT, KEY.UP, KEY.DOWN, KEY.ENTER].indexOf(k) !== -1) e.preventDefault();
});
var searchReturn = false;

registerKeys();
loadHome();
