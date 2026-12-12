/*!
{
  "id": "app.iamusic.cover.itunes",
  "name": "iTunes 封面源",
  "version": "1.0.0",
  "api": 1,
  "capabilities": ["cover"],
  "author": "iA-Music",
  "homepage": "https://github.com/zhaoxuan-inside/iA-Music",
  "notes": "通过 iTunes Search API 搜索曲目并获取高清专辑封面"
}
*/

var CFG = {
  api: 'https://itunes.apple.com/search',
  ua: 'iA-Music/2.0 (https://github.com/HardStone/iA-Music)'
};

function health() {
  return IA.fetch({
    url: CFG.api + '?term=music&entity=song&limit=1',
    headers: { 'User-Agent': CFG.ua }
  }).then(function (r) {
    return r.status >= 200 && r.status < 400;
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
  var term = (artist ? artist + ' ' : '') + title;
  var url = CFG.api + '?term=' + encodeURIComponent(term) + '&entity=song&limit=5';
  return IA.fetch({ url: url, headers: { 'User-Agent': CFG.ua } })
    .then(function (r) {
      if (r.status !== 200) return null;
      var data = JSON.parse(r.body);
      var results = (data && data.results) || [];
      for (var i = 0; i < results.length; i++) {
        var art = results[i] && results[i].artworkUrl100;
        if (art) {
          var hi = String(art).replace('100x100bb', '600x600bb');
          return { url: hi };
        }
      }
      return null;
    })
    .catch(function () {
      return null;
    });
}
