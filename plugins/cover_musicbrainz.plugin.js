/*!
{
  "id": "app.iamusic.cover.musicbrainz",
  "name": "MusicBrainz 封面源",
  "version": "1.0.0",
  "api": 1,
  "capabilities": ["cover"],
  "author": "iA-Music",
  "homepage": "https://github.com/zhaoxuan-inside/iA-Music",
  "notes": "通过 MusicBrainz 与 Cover Art Archive 获取专辑封面"
}
*/

var CFG = {
  mb: 'https://musicbrainz.org/ws/2/recording/',
  caa: 'https://coverartarchive.org/release/',
  ua: 'iA-Music/2.0 (https://github.com/HardStone/iA-Music)'
};

function health() {
  return IA.fetch({
    url: 'https://musicbrainz.org/',
    method: 'HEAD',
    headers: { 'User-Agent': CFG.ua }
  }).then(function (r) {
    return r.status >= 200 && r.status < 500;
  }).catch(function () {
    return false;
  });
}

function fetchCover(q) {
  var title = String((q && q.title) || '').trim();
  var artist = String((q && q.artist) || '').trim();
  if (!title) {
    return Promise.resolve(null);
  }
  var query = 'recording:"' + title + '"' + (artist ? ' AND artist:"' + artist + '"' : '');
  var mbUrl = CFG.mb + '?query=' + encodeURIComponent(query) + '&fmt=json&limit=5';
  return IA.fetch({ url: mbUrl, headers: { 'User-Agent': CFG.ua } })
    .then(function (r) {
      if (r.status !== 200) return null;
      var data = JSON.parse(r.body);
      var recs = (data && data.recordings) || [];
      var releaseIds = [];
      for (var i = 0; i < recs.length; i++) {
        var rels = recs[i] && recs[i].releases;
        if (rels && rels.length > 0 && rels[0].id) {
          releaseIds.push(rels[0].id);
        }
      }
      if (releaseIds.length === 0) return null;
      function tryNext(idx) {
        if (idx >= releaseIds.length) return Promise.resolve(null);
        return IA.fetch({
          url: CFG.caa + encodeURIComponent(releaseIds[idx]),
          headers: { 'User-Agent': CFG.ua }
        }).then(function (cr) {
          if (cr.status === 200) {
            var cd = JSON.parse(cr.body);
            var imgs = (cd && cd.images) || [];
            for (var j = 0; j < imgs.length; j++) {
              var thumb = imgs[j] && imgs[j].thumbnails && imgs[j].thumbnails.small;
              if (thumb) return { url: String(thumb).replace(/^http:\/\//i, 'https://') };
            }
          }
          return tryNext(idx + 1);
        }).catch(function () {
          return tryNext(idx + 1);
        });
      }
      return tryNext(0);
    })
    .catch(function () {
      return null;
    });
}
