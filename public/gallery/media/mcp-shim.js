// Static local photo & portrait shim for William Shakespeare demo gallery artifacts.
(function () {
  var mapPromise = null;
  var b64Cache = new Map();

  function loadMap() {
    if (!mapPromise) {
      mapPromise = fetch('/gallery/media/ref-map.json')
        .then(function (r) { return r.json(); })
        .catch(function () { return {}; });
    }
    return mapPromise;
  }

  function fetchAsBase64(url) {
    if (b64Cache.has(url)) return b64Cache.get(url);
    var p = fetch(url)
      .then(function (r) {
        if (!r.ok) throw new Error('HTTP ' + r.status);
        return r.arrayBuffer();
      })
      .then(function (buf) {
        var bytes = new Uint8Array(buf);
        var chunks = [];
        for (var i = 0; i < bytes.length; i += 0x8000) {
          chunks.push(String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000)));
        }
        return btoa(chunks.join(''));
      });
    b64Cache.set(url, p);
    return p;
  }

  var mcp = {
    callTool: function (_server, tool, input) {
      input = input || {};
      if (tool === 'get_entity') {
        var ref = String(input.reference || '');
        var slug = ref.split('@')[0].replace(/[^a-z0-9_]/gi, '');
        if (!slug) return Promise.resolve({ content: [] });
        var pUrl = '/gallery/media/portraits/' + slug + '.webp';
        return fetchAsBase64(pUrl)
          .then(function (data) {
            return { content: [{ type: 'image', mimeType: 'image/webp', data: data }] };
          })
          .catch(function () {
            return { content: [] };
          });
      }
      if (tool === 'fetch') {
        var refs = Array.isArray(input.references)
          ? input.references
          : (input.reference ? [input.reference] : []);
        var folder = input.size === 'full' ? 'photos' : 'thumbs';
        return loadMap().then(function (map) {
          return Promise.all(
            refs.map(function (r) {
              var pid = map[r];
              if (!pid) return Promise.resolve(null);
              return fetchAsBase64('/gallery/media/' + folder + '/' + pid + '.webp').catch(function () {
                return null;
              });
            })
          ).then(function (results) {
            var content = [];
            var items = [];
            for (var i = 0; i < refs.length; i++) {
              if (results[i]) {
                var idx = content.length;
                content.push({ type: 'image', mimeType: 'image/webp', data: results[i] });
                items.push({ reference: refs[i], image_content_index: idx });
              } else {
                items.push({ reference: refs[i] });
              }
            }
            return { content: content, payload: { items: items } };
          });
        });
      }
      return Promise.resolve({ content: [], payload: { results: [] } });
    },
  };

  window.claude = window.claude || {};
  window.claude.use = function (cap) {
    if (cap === 'mcp') return mcp;
    return null;
  };
})();
