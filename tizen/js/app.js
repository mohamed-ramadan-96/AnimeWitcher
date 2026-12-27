'use strict';
/* AnimeWitcher Tizen TV client (v0.1 skeleton).
   Data: AnimeWitcher native catalog on Firestore REST (public reads, no auth),
   same endpoints as lib/core/extensions/providers/animewitcher_native_provider.dart.
   Playback: Samsung AVPlay. No frameworks, no bundled media, posters remote+lazy. */

var PROJECT = 'animewitcher-1c66d';
var FS = 'https://firestore.googleapis.com/v1/projects/' + PROJECT +
         '/databases/(default)/documents';

/* ---------- tiny helpers ---------- */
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

/* Firestore REST value decoding (subset of _firestoreValue in Dart). */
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
function getDoc(path) {
  return fetchJson(FS + '/' + path).then(docHit);
}

/* ---------- catalog mapping ---------- */
function posterOf(hit) {
  if (!hit) return '';
  var p = hit.poster || {};
  return hit.poster_uri || p.medium || p.large || hit.cover_uri || '';
}
function titleOf(hit) {
  return hit.name || hit.english_title || hit._id || '';
}
function subOf(hit) {
  var d = hit.details || {};
  var parts = [];
  if (d.year || hit.year) parts.push(d.year || hit.year);
  if (hit.type || d.type) parts.push(hit.type || d.type);
  if (d.state || d.status) parts.push(d.state || d.status);
  if (d.mal_mean || d.mal_score) parts.push('★ ' + (d.mal_mean || d.mal_score));
  return parts.join(' • ');
}

/* ---------- app state / views ---------- */
var view = 'home';
var homeRows = [];        // [{title, items:[hit]}]
var focus = { row: 0, col: 0 };
var currentAnime = null;
var episodes = [];
var epFocus = 0;
var servers = [];
var serverFocus = 0;
var EP_COLS = 8;

function show(name) {
  view = name;
  ['home', 'details', 'servers', 'player'].forEach(function (v) {
    $('view-' + v).classList.toggle('hidden', v !== name);
  });
  $('topbar').style.display = name === 'player' ? 'none' : '';
}

/* Lazy posters: only load when near viewport; browser cache capped by TV. */
var posterObserver = ('IntersectionObserver' in window)
  ? new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (e.isIntersecting) {
          e.target.src = e.target.getAttribute('data-src');
          posterObserver.unobserve(e.target);
        }
      });
    }, { rootMargin: '400px' })
  : null;
function lazyImg(url) {
  var img = document.createElement('img');
  img.alt = '';
  if (posterObserver && url) { img.setAttribute('data-src', url); posterObserver.observe(img); }
  else img.src = url;
  return img;
}

/* ---------- home ---------- */
function catalogQuery(offset, limit) {
  return runQuery({
    from: [{ collectionId: 'anime_list' }],
    select: { fields: ['name', 'english_title', 'poster_uri', 'cover_uri', 'poster', 'type', 'details']
      .map(function (f) { return { fieldPath: f }; }) },
    orderBy: [{ field: { fieldPath: 'details.mal_rank' }, direction: 'ASCENDING' }],
    offset: offset,
    limit: limit
  });
}
function moviesQuery(limit) {
  /* Same as Flutter global ranking movies: type=فيلم, mal_rank order.
     Verified live against Firestore REST (composite index exists). */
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
/* Latest episodes mirror Flutter getLatestHomeEpisodes: official 'recent'
   Algolia index (newest first), app id/key from Settings/constants
   search_settings, exactly as _refreshRemoteConstants reads them. */
function latestEpisodesQuery(limit) {
  return getDoc('Settings/constants').then(function (doc) {
    var ss = (doc && doc.search_settings) || {};
    var appId = ss.app_id_v3 || ss.app_id || '';
    var apiKey = ss.api_key || ss.search_api_key || '';
    if (!appId || !apiKey || ss.is_search_active === false) return [];
    return fetchJson('https://' + appId + '-dsn.algolia.net/1/indexes/recent/query', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json',
                 'X-Algolia-Application-Id': appId,
                 'X-Algolia-API-Key': apiKey },
      body: JSON.stringify({ params: 'query=&hitsPerPage=' + limit +
                             '&page=0&attributesToHighlight=[]' })
    }).then(function (res) {
      return (res.hits || []).map(function (h) {
        return {
          _id: h.anime_id || h.name || '',
          name: h.name || h.title || '',
          poster_uri: h.poster_uri || h.poster_url_aniList || '',
          poster: h.poster || {},
          type: h.type || '',
          _epId: h.episode_id || '',
          _epName: h.episode_name ||
            (h.episode_number != null ? 'الحلقة ' + h.episode_number : '')
        };
      }).filter(function (i) { return i._id; });
    });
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
      ].filter(function (r) { return r.items.length; });
      $('home-loading').classList.add('hidden');
      renderHome();
    })
    .catch(function (e) {
      $('home-loading').textContent = 'تعذر تحميل الكتالوج: ' + e.message;
    });
}
function renderHome() {
  var wrap = $('rows');
  wrap.innerHTML = '';
  homeRows.forEach(function (row, ri) {
    var rowEl = document.createElement('div');
    rowEl.className = 'row';
    rowEl.innerHTML = '<div class="row-title">' + esc(row.title) + '</div>';
    var track = document.createElement('div');
    track.className = 'row-track';
    row.items.forEach(function (item, ci) {
      var card = document.createElement('div');
      card.className = 'card' + (ri === focus.row && ci === focus.col ? ' focused' : '');
      card.appendChild(lazyImg(posterOf(item)));
      var t = document.createElement('div');
      t.className = 't';
      t.textContent = titleOf(item);
      card.appendChild(t);
      if (item._epName) {
        var sub = document.createElement('div');
        sub.className = 's';
        sub.textContent = item._epName;
        card.appendChild(sub);
      }
      track.appendChild(card);
    });
    rowEl.appendChild(track);
    wrap.appendChild(rowEl);
  });
  scrollFocusedIntoView();
}
function scrollFocusedIntoView() {
  var el = document.querySelector('.focused');
  if (el && el.scrollIntoView) el.scrollIntoView({ block: 'nearest', inline: 'nearest' });
}
function moveHome(dx, dy) {
  if (!homeRows.length) return;
  focus.row = Math.max(0, Math.min(homeRows.length - 1, focus.row + dy));
  var len = homeRows[focus.row].items.length;
  focus.col = Math.max(0, Math.min(len - 1, focus.col + dx));
  renderHome();
}

/* ---------- details + episodes ---------- */
var pendingEpisodeId = '';
function openDetails(item) {
  pendingEpisodeId = item._epId || '';
  currentAnime = item;
  show('details');
  $('details-poster').src = posterOf(item);
  $('details-title').textContent = titleOf(item);
  $('details-sub').textContent = subOf(item);
  $('details-story').textContent = '';
  $('episodes').innerHTML = '';
  $('details-loading').classList.remove('hidden');
  getDoc('anime_list/' + encodeURIComponent(item._id))
    .then(function (doc) {
      if (!doc) return;
      currentAnime = doc;
      $('details-title').textContent = titleOf(doc);
      $('details-sub').textContent = subOf(doc);
      $('details-story').textContent =
        String(doc.story || doc.description || '').replace(/<[^>]+>/g, '');
      if (posterOf(doc)) $('details-poster').src = posterOf(doc);
    })
    .catch(function () { /* header from card data is enough */ });
  loadEpisodes(item._id);
}
function episodeRecord(doc, i) {
  var num = doc.episode_number || doc.episodeNumber || doc.episode || doc.number;
  return {
    id: doc.doc_id || doc._id,
    number: num != null ? num : i + 1,
    name: doc.name || doc.episode_name || doc.title || ('الحلقة ' + (num != null ? num : i + 1)),
    sort: doc.sortOrder || doc.sort_order || doc.sort || 0
  };
}
function loadEpisodes(animeId) {
  var url = FS + '/anime_list/' + encodeURIComponent(animeId) + '/episodes?pageSize=1000';
  fetchJson(url)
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
      var raw = (doc && doc.episodes) || [];
      episodes = raw.map(function (ep, i) {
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
  renderEpisodes();
  /* From latest row: jump straight to that episode's servers. */
  if (pendingEpisodeId) {
    var want = String(pendingEpisodeId);
    pendingEpisodeId = '';
    for (var i = 0; i < episodes.length; i++) {
      if (String(episodes[i].id) === want) {
        epFocus = i;
        openServers(episodes[i]);
        break;
      }
    }
  }
}
function renderEpisodes() {
  var wrap = $('episodes');
  wrap.innerHTML = '';
  episodes.slice(0, 400).forEach(function (ep, i) {
    var el = document.createElement('div');
    el.className = 'ep' + (i === epFocus ? ' focused' : '');
    el.textContent = ep.name;
    wrap.appendChild(el);
  });
  if (!episodes.length) wrap.innerHTML = '<div class="msg">لا توجد حلقات</div>';
  scrollFocusedIntoView();
}
function moveEpisodes(dx, dy) {
  if (!episodes.length) return;
  epFocus = Math.max(0, Math.min(episodes.length - 1, epFocus + dx + dy * EP_COLS));
  renderEpisodes();
}

/* ---------- servers ---------- */
function serverRecord(s) {
  return {
    name: s.name || '', link: s.link || '', quality: s.quality || '',
    direct: s.direct_link === true || s.directLink === true,
    visible: s.visible == null ? true : s.visible === true
  };
}
function openServers(ep) {
  show('servers');
  $('servers-title').textContent = titleOf(currentAnime) + ' — ' + ep.name;
  $('servers').innerHTML = '';
  $('servers-loading').classList.remove('hidden');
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
      renderServers();
    })
    .catch(function (e) {
      $('servers-loading').textContent = 'تعذر تحميل السيرفرات: ' + e.message;
    });
}
function renderServers() {
  var wrap = $('servers');
  wrap.innerHTML = '';
  servers.forEach(function (s, i) {
    var el = document.createElement('div');
    el.className = 'server' + (i === serverFocus ? ' focused' : '');
    el.innerHTML = esc(s.name) + ' <span class="q">' + esc(s.quality) + '</span>';
    wrap.appendChild(el);
  });
  if (!servers.length) wrap.innerHTML = '<div class="msg">لا توجد سيرفرات</div>';
  scrollFocusedIntoView();
}

/* ---------- stream resolution (simplest paths first) ---------- */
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
    /* STUB: GoFile needs account-token + content API dance
       (see witanime_playback.dart GoFile resolver). Not in v1. */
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
function playServer(server, epName) {
  show('player');
  $('player-title').textContent = titleOf(currentAnime) + ' — ' + epName;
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
    else if (view === 'details') { show('home'); renderHome(); }
    else if (window.tizen && tizen.application) tizen.application.getCurrentApplication().exit();
    e.preventDefault();
    return;
  }
  /* RTL: visual right = previous item, visual left = next item. */
  if (view === 'home') {
    if (k === KEY.LEFT) moveHome(1, 0);
    else if (k === KEY.RIGHT) moveHome(-1, 0);
    else if (k === KEY.DOWN) moveHome(0, 1);
    else if (k === KEY.UP) moveHome(0, -1);
    else if (k === KEY.ENTER && homeRows.length) {
      openDetails(homeRows[focus.row].items[focus.col]);
    }
  } else if (view === 'details') {
    if (k === KEY.LEFT) moveEpisodes(1, 0);
    else if (k === KEY.RIGHT) moveEpisodes(-1, 0);
    else if (k === KEY.DOWN) moveEpisodes(0, 1);
    else if (k === KEY.UP) moveEpisodes(0, -1);
    else if (k === KEY.ENTER && episodes.length) openServers(episodes[epFocus]);
  } else if (view === 'servers') {
    if (k === KEY.DOWN) { serverFocus = Math.min(servers.length - 1, serverFocus + 1); renderServers(); }
    else if (k === KEY.UP) { serverFocus = Math.max(0, serverFocus - 1); renderServers(); }
    else if (k === KEY.ENTER && servers.length) {
      playServer(servers[serverFocus], episodes[epFocus] ? episodes[epFocus].name : '');
    }
  }
  if ([KEY.LEFT, KEY.RIGHT, KEY.UP, KEY.DOWN, KEY.ENTER].indexOf(k) !== -1) e.preventDefault();
});

registerKeys();
loadHome();
