import Foundation

/// 站点目标页的渲染脚本：按站点与目标 ID 找目标容器、只在容器内安全展开正文、
/// 识别登录/拦截/错误页。脚本由 `ClipWebRenderSession` 在渲染后按轮询调用。
enum ClipSiteCaptureScript {

    static func stepScript(for target: ClipSiteTarget) -> String {
        let config = target.scriptConfig
        let data = (try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])) ?? Data("{}".utf8)
        let json = String(decoding: data, as: UTF8.self)
        return script.replacingOccurrences(of: "__SILVICS_SITE_CONFIG__", with: json)
    }

    private static let script = #"""
    (function () {
      var cfg = __SILVICS_SITE_CONFIG__;
      var state = window.__silvicsSiteCapture;
      if (!state || state.version !== 1) {
        state = window.__silvicsSiteCapture = {
          version: 1, clicked: [], clickCount: 0, lastClick: '', findRoot: null
        };
      }
      function norm(value) { return String(value || '').replace(/\s+/g, ' ').trim(); }
      function esc(value) { return String(value || '').replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }
      function visible(el) {
        if (!el) { return false; }
        try {
          var rects = el.getClientRects ? el.getClientRects() : null;
          if (rects && rects.length > 0) { return true; }
          var rect = el.getBoundingClientRect ? el.getBoundingClientRect() : null;
          return !!(rect && (rect.width > 0 || rect.height > 0));
        } catch (e) { return true; }
      }
      function pathOf(raw) {
        try { return new URL(raw, location.href).pathname; } catch (e) { return ''; }
      }
      function textLength(nodes) {
        var total = 0;
        for (var i = 0; i < nodes.length; i++) { total += norm(nodes[i].textContent).length; }
        return total;
      }
      function clickAllowed(candidates) {
        for (var i = 0; i < candidates.length; i++) {
          var el = candidates[i];
          if (!el || !visible(el)) { continue; }
          if (el.tagName === 'A') {
            var href = String(el.getAttribute('href') || '').trim().toLowerCase();
            if (href && !/^(javascript:|#)/.test(href)) { continue; }
          }
          if (state.clicked.indexOf(el) >= 0) { continue; }
          if (state.clickCount >= 2) { break; }
          try { el.click(); } catch (e) { continue; }
          state.clicked.push(el);
          state.clickCount += 1;
          state.lastClick = norm(el.textContent).slice(0, 60);
          return true;
        }
        return false;
      }
      function hasPendingClick(candidates) {
        if (state.clickCount >= 2) { return false; }
        for (var i = 0; i < candidates.length; i++) {
          var el = candidates[i];
          if (!el || !visible(el)) { continue; }
          if (el.tagName === 'A') {
            var href = String(el.getAttribute('href') || '').trim().toLowerCase();
            if (href && !/^(javascript:|#)/.test(href)) { continue; }
          }
          if (state.clicked.indexOf(el) < 0) { return true; }
        }
        return false;
      }

      // ---- X ----
      function xStatusMatches(raw) {
        var p = pathOf(raw);
        var m = String(p || '').match(/\/status(?:es)?\/(\d+)(?:\/|$)/);
        return !!(m && m[1] === String(cfg.id));
      }
      function xBodyNodes(article) {
        if (!article) { return []; }
        var nodes = article.querySelectorAll('[data-testid="tweetText"]');
        if (nodes.length) { return Array.prototype.slice.call(nodes); }
        nodes = article.querySelectorAll('div[dir="auto"][lang].whitespace-pre-wrap');
        if (nodes.length) { return Array.prototype.slice.call(nodes); }
        nodes = article.querySelectorAll('div[dir="auto"][lang]');
        return Array.prototype.slice.call(nodes);
      }
      function xFindStatusTarget() {
        var articles = document.querySelectorAll('main article, article');
        var best = null, bestScore = -1;
        for (var i = 0; i < articles.length; i++) {
          var article = articles[i];
          var matched = false;
          var times = article.querySelectorAll('time');
          for (var j = 0; j < times.length && !matched; j++) {
            var time = times[j];
            var anchor = time.closest ? time.closest('a[href]') : null;
            if (anchor && xStatusMatches(anchor.getAttribute('href'))) { matched = true; break; }
            var holder = time.closest ? time.closest('[role="link"]') : null;
            if (holder) {
              var holderLinks = holder.querySelectorAll('a[href]');
              for (var k = 0; k < holderLinks.length; k++) {
                if (xStatusMatches(holderLinks[k].getAttribute('href'))) { matched = true; break; }
              }
            }
          }
          if (!matched) {
            var links = article.querySelectorAll('a[href*="/status"]');
            for (var l = 0; l < links.length; l++) {
              if (xStatusMatches(links[l].getAttribute('href'))) { matched = true; break; }
            }
          }
          if (!matched) { continue; }
          var length = textLength(xBodyNodes(article));
          var nested = article.parentElement && article.parentElement.closest
            ? article.parentElement.closest('article') : null;
          var score = length + (nested ? 0 : 1000000);
          if (score > bestScore) { bestScore = score; best = article; }
        }
        return best;
      }
      function xExpandCandidates(article) {
        var candidates = [];
        if (!article) { return candidates; }
        var byTestId = article.querySelectorAll('[data-testid="tweet-text-show-more-link"]');
        for (var i = 0; i < byTestId.length; i++) {
          var el = byTestId[i];
          if (el.closest && el.closest('article') !== article) { continue; }
          var label = norm(el.textContent).toLowerCase();
          if (label === 'show less' || label === '显示更少' || label === '收起') { continue; }
          candidates.push(el);
        }
        var buttons = article.querySelectorAll('button, [role="button"]');
        for (var j = 0; j < buttons.length; j++) {
          var b = buttons[j];
          if (b.closest && b.closest('article') !== article) { continue; }
          var text = norm(b.textContent).toLowerCase();
          if (text === 'show more' || text === '显示更多' || text === '顯示更多') {
            if (candidates.indexOf(b) < 0) { candidates.push(b); }
          }
        }
        return candidates;
      }
      function xArticleBodyNodes(article) {
        if (!article) { return []; }
        var nodes = article.querySelectorAll('[data-testid="tweetText"]');
        if (nodes.length) { return Array.prototype.slice.call(nodes); }
        nodes = article.querySelectorAll('div[dir="auto"][lang].whitespace-pre-wrap');
        if (nodes.length) { return Array.prototype.slice.call(nodes); }
        nodes = article.querySelectorAll('div[dir="auto"][lang]');
        if (nodes.length) { return Array.prototype.slice.call(nodes); }
        nodes = article.querySelectorAll('p');
        if (nodes.length) { return Array.prototype.slice.call(nodes); }
        return [article];
      }
      function xFindArticleTarget() {
        var nodes = document.querySelectorAll(
          '[data-testid="article"], [data-testid*="article"], [data-testid*="longform"], ' +
          '[data-testid*="note"], article, [role="article"]'
        );
        var list = Array.prototype.slice.call(nodes);
        var items = [];
        for (var i = 0; i < list.length; i++) {
          var el = list[i];
          var textLen = norm(el.innerText || el.textContent).length;
          if (textLen < 20) { continue; }
          var selfEvidence = false;
          var otherEvidence = false;
          var links = el.querySelectorAll('a[href*="/article/"]');
          for (var l = 0; l < links.length; l++) {
            var p = pathOf(links[l].getAttribute('href'));
            var m = String(p || '').match(/\/article\/(\d+)(?:\/|$)/);
            if (!m) { continue; }
            if (m[1] === String(cfg.id)) { selfEvidence = true; } else { otherEvidence = true; }
          }
          var attrs = ['data-article-id'];
          for (var a = 0; a < attrs.length; a++) {
            var v = el.getAttribute ? el.getAttribute(attrs[a]) : null;
            if (v && v === String(cfg.id)) { selfEvidence = true; }
          }
          var testid = (el.getAttribute && el.getAttribute('data-testid')) || '';
          // 目标 ID 必须整段命中：`article-12345` 不能当作 `1234` 的证据。
          if (testid && new RegExp('(^|[^0-9a-z])' + esc(String(cfg.id)) + '([^0-9a-z]|$)', 'i').test(testid)) {
            selfEvidence = true;
          }
          var nested = el.parentElement && el.parentElement.closest
            ? el.parentElement.closest('article, [role="article"], [data-testid="article"]') : null;
          var score = textLen;
          if (!nested) { score += 100000; }
          if (el.closest && el.closest('main')) { score += 50000; }
          if (testid && /article|longform|note/i.test(testid)) { score += 200000; }
          items.push({ el: el, self: selfEvidence, other: otherEvidence, score: score });
        }
        function pick(pool) {
          var best = null, bestScore = -1;
          for (var k = 0; k < pool.length; k++) {
            if (pool[k].score > bestScore) { bestScore = pool[k].score; best = pool[k].el; }
          }
          return best;
        }
        var withSelf = items.filter(function (item) { return item.self; });
        if (withSelf.length) { return pick(withSelf); }
        var withoutOther = items.filter(function (item) { return !item.other; });
        if (withoutOther.length) { return pick(withoutOther); }
        return null;
      }
      function xFindTarget() {
        if (cfg.kind === 'xArticle') { return xFindArticleTarget(); }
        return xFindStatusTarget();
      }
      function xHasAnyContent() {
        if (cfg.kind === 'xArticle') {
          return !!document.querySelector(
            '[data-testid="article"], [data-testid*="longform"], [data-testid*="note"], article, [role="article"]'
          );
        }
        return !!(document.querySelector('main article, article'));
      }
      function xWall(hasContent) {
        var bodyText = norm(document.body ? (document.body.innerText || document.body.textContent) : '').slice(0, 4000);
        var lower = bodyText.toLowerCase();
        if (!hasContent) {
          if (document.querySelector('[data-testid="login"], [data-testid="signup"], form[action*="flow/login"], input[autocomplete="username"]')) {
            return 'login';
          }
          if (/sign in to x|log in to x|join x today|不要错过你感兴趣的内容|登录 x|创建账号|使用 apple 登录|手机号、邮箱或用户名/.test(lower)) {
            return 'login';
          }
          if (/rate limit|too many requests|请求过于频繁|请稍后再试|something went wrong\. try reloading|出错了，请重试/.test(lower)) {
            return 'blocked';
          }
        }
        if (/this post is unavailable|this post is not available|this tweet is unavailable|此帖子不可用|这条帖子不可用|account suspended|账号已被冻结|this account doesn't exist|该账号不存在|the thing you're looking for doesn't exist|你正在寻找的页面不存在/.test(lower)) {
          return 'unavailable';
        }
        if (!hasContent) {
          if (/rate limit|too many requests|请求过于频繁|请稍后再试/.test(lower)) { return 'blocked'; }
          if (/sign in to x|log in to x|join x today|登录 x|创建账号|登录/.test(lower) && bodyText.length < 1200) {
            return 'login';
          }
        }
        return '';
      }

      // ---- 知乎 ----
      function zhihuRichNodes(root) {
        if (!root) { return []; }
        if (root.matches && root.matches('.RichText, .RichContent-inner, [data-za-detail-view-element_name="RichText"]')) {
          return [root];
        }
        var nodes = root.querySelectorAll('.RichText, .RichContent-inner, [data-za-detail-view-element_name="RichText"]');
        var list = Array.prototype.slice.call(nodes);
        var out = [];
        for (var i = 0; i < list.length; i++) {
          var skip = false;
          for (var j = 0; j < list.length; j++) {
            if (i !== j && list[j].contains && list[j].contains(list[i])) { skip = true; break; }
          }
          if (!skip) { out.push(list[i]); }
        }
        return out;
      }
      function zhihuClimb(node) {
        var cur = node;
        var firstWithBody = null;
        var matcher = '.AnswerItem, .ContentItem, [data-za-detail-view-element_name="AnswerItem"], [data-za-detail-view-path-module="AnswerItem"], article, .List-item, .Post-Main, .Post-RichTextContainer, .Post-Content';
        while (cur && cur !== document.body && cur !== document.documentElement) {
          if (cur.matches && cur.matches(matcher)) { return cur; }
          if (!firstWithBody && cur.querySelector && cur.querySelector('.RichText, .RichContent-inner')) {
            firstWithBody = cur;
          }
          cur = cur.parentElement;
        }
        return firstWithBody;
      }
      function zhihuPathIDs(raw, kind) {
        var path = String(pathOf(raw) || '');
        var pattern = kind === 'zhihuArticle'
          ? /(?:\/p\/|\/article\/)(\d+)(?:\/|$)/g
          : /\/question\/(\d+)(?:\/|$)/g;
        var ids = [];
        var m;
        while ((m = pattern.exec(path))) {
          ids.push(m[1]);
          if (pattern.lastIndex === m.index) { pattern.lastIndex += 1; }
        }
        return ids;
      }
      function zhihuNumericIDs(text, kind) {
        var ids = [];
        if (!text) { return ids; }
        var keys = kind === 'zhihuArticle' ? '(?:articleId|postId|itemId)' : '(?:questionId|question_id|itemId)';
        var re = new RegExp('["\']?' + keys + '["\']?\\s*[:=]\\s*["\']?\\s*(\\d+)', 'gi');
        var m;
        while ((m = re.exec(String(text)))) { ids.push(m[1]); }
        return ids;
      }
      function zhihuEvidence(el, kind) {
        var target = String(cfg.id);
        var selfEv = false;
        var otherEv = false;
        function collect(ids) {
          for (var i = 0; i < ids.length; i++) {
            if (String(ids[i]) === target) { selfEv = true; } else { otherEv = true; }
          }
        }
        var roots = [el];
        var cur = el;
        var depth = 0;
        while (cur && cur !== document.body && depth < 6) {
          var hasIdentity = cur.getAttribute && (
            cur.getAttribute('data-zop') || cur.getAttribute('data-za-extra-module') ||
            cur.getAttribute('data-article-id') || cur.getAttribute('data-post-id') ||
            cur.getAttribute('data-question-id') || cur.getAttribute('data-item-id')
          );
          if (hasIdentity && roots.indexOf(cur) < 0) { roots.push(cur); break; }
          cur = cur.parentElement;
          depth += 1;
        }
        for (var r = 0; r < roots.length; r++) {
          var root = roots[r];
          if (!root || !root.getAttribute) { continue; }
          // 只信显式带类型的属性；`data-id` 常是容器序号，不当作实体 ID。
          var plainAttrs = kind === 'zhihuArticle'
            ? ['data-article-id', 'data-post-id', 'data-item-id']
            : ['data-question-id', 'data-item-id'];
          for (var a = 0; a < plainAttrs.length; a++) {
            var v = root.getAttribute(plainAttrs[a]);
            if (v && /^\d+$/.test(String(v).trim())) {
              collect([String(v).trim()]);
            }
          }
          var idAttr = String(root.getAttribute('id') || '');
          var nameAttr = String(root.getAttribute('name') || '');
          var idMatch = idAttr.match(kind === 'zhihuArticle' ? /^(?:article|post)[-_](\d+)$/ : /^question[-_](\d+)$/);
          if (idMatch) { collect([idMatch[1]]); }
          var nameMatch = nameAttr.match(/^\d+$/);
          if (nameMatch) { collect([nameMatch[0]]); }
          var identityAttrs = ['data-zop', 'data-za-extra-module', 'data-za-detail-view-id', 'data-za-module'];
          for (var z = 0; z < identityAttrs.length; z++) {
            var raw = root.getAttribute(identityAttrs[z]);
            if (!raw) { continue; }
            if (identityAttrs[z] === 'data-za-detail-view-id' && /^\d+$/.test(String(raw).trim())) {
              collect([String(raw).trim()]);
            } else {
              collect(zhihuNumericIDs(raw, kind));
            }
          }
        }
        for (var r2 = 0; r2 < roots.length; r2++) {
          var linkRoot = roots[r2];
          if (!linkRoot || !linkRoot.querySelectorAll) { continue; }
          var links = linkRoot.querySelectorAll('a[href], meta[itemprop="url"]');
          for (var l = 0; l < links.length; l++) {
            var link = links[l];
            var href = link.getAttribute('href') || link.getAttribute('content') || '';
            if (!href) { continue; }
            collect(zhihuPathIDs(href, kind));
          }
        }
        return { self: selfEv, other: otherEv };
      }
      function zhihuFindAnswer(id) {
        var candidates = [];
        function add(node) {
          if (!node) { return; }
          var container = zhihuClimb(node);
          if (container && candidates.indexOf(container) < 0) { candidates.push(container); }
        }
        var pattern = new RegExp('(?:itemId|answerId|answer_id)(?:&quot;|["\'])?\\s*[:=]\\s*(?:&quot;|["\'])?' + esc(id) + '(?:\\D|$)', 'i');
        var nodes = document.querySelectorAll('[data-zop], [data-za-extra-module], [name], [id], meta[itemprop="url"]');
        for (var i = 0; i < nodes.length; i++) {
          var el = nodes[i];
          var attrs = ['data-zop', 'data-za-extra-module', 'name', 'id', 'content'];
          var hit = false;
          for (var j = 0; j < attrs.length; j++) {
            var value = el.getAttribute ? el.getAttribute(attrs[j]) : null;
            if (!value) { continue; }
            if (value === String(id) || value === 'answer-' + id
                || value.indexOf('/answer/' + id) >= 0 || pattern.test(value)) {
              hit = true;
              break;
            }
          }
          if (hit) { add(el); }
        }
        var links = document.querySelectorAll('a[href*="/answer/' + String(id) + '"]');
        for (var l = 0; l < links.length; l++) { add(links[l]); }
        var best = null, bestLen = -1;
        for (var c = 0; c < candidates.length; c++) {
          var length = textLength(zhihuRichNodes(candidates[c]));
          if (length > bestLen) { bestLen = length; best = candidates[c]; }
        }
        return best;
      }
      function zhihuFindQuestion() {
        var nodes = document.querySelectorAll('.RichText, .RichContent-inner, [data-za-detail-view-element_name="RichText"]');
        var best = null, bestScore = -1;
        for (var i = 0; i < nodes.length; i++) {
          var node = nodes[i];
          var length = norm(node.textContent).length;
          if (length <= 20) { continue; }
          var evidence = zhihuEvidence(node, 'zhihuQuestion');
          if (!evidence.self && evidence.other) { continue; }
          var root = zhihuClimb(node) || (node.parentElement || node);
          var score = length + (evidence.self ? 100000000 : 0);
          if (score > bestScore) {
            best = root;
            bestScore = score;
          }
        }
        return best;
      }
      function zhihuFindArticle() {
        var nodes = document.querySelectorAll('.Post-RichTextContainer, .Post-Main, article, .RichText, .RichContent-inner');
        var best = null, bestScore = -1;
        for (var i = 0; i < nodes.length; i++) {
          var el = nodes[i];
          var rich = zhihuRichNodes(el);
          if (!rich.length) { continue; }
          var length = textLength(rich);
          var evidence = zhihuEvidence(el, 'zhihuArticle');
          if (!evidence.self && evidence.other) { continue; }
          var score = length + (evidence.self ? 100000000 : 0);
          if (score > bestScore) {
            bestScore = score;
            best = el;
          }
        }
        return best;
      }
      function zhihuFindTarget() {
        if (cfg.kind === 'zhihuAnswer') { return zhihuFindAnswer(cfg.id); }
        if (cfg.kind === 'zhihuArticle') { return zhihuFindArticle(); }
        return zhihuFindQuestion();
      }
      function zhihuExpandCandidates(root) {
        var candidates = [];
        if (!root) { return candidates; }
        var allowed = {
          '阅读全文': 1, '展开阅读全文': 1, '显示全部': 1, '展开全部': 1,
          '展开': 1, 'read more': 1, 'show more': 1
        };
        var nodes = root.querySelectorAll('button, [role="button"], a, .ContentItem-expandButton, .ContentItem-more');
        for (var i = 0; i < nodes.length; i++) {
          var el = nodes[i];
          var label = norm(el.textContent).toLowerCase();
          if (!allowed[label] && label.indexOf('展开剩余') !== 0) { continue; }
          if (el.closest && el.closest('.Comment, .Comments-container')) { continue; }
          candidates.push(el);
        }
        return candidates;
      }
      function zhihuHasAnyContent() {
        return !!(document.querySelector('.RichText, .RichContent-inner'));
      }
      function zhihuWall(hasContent) {
        var bodyText = norm(document.body ? (document.body.innerText || document.body.textContent) : '').slice(0, 5000);
        var lower = bodyText.toLowerCase();
        if (!hasContent) {
          if (document.querySelector('.SignFlow, .SignFlowModal, form[action*="signin"], [data-testid="sign-in"]')) {
            return 'login';
          }
          if (/登录后查看|登录知乎|扫码登录|密码登录|立即登录|请先登录|登录\/注册|sign in to continue/.test(lower)) {
            return 'login';
          }
          if (/安全验证|系统检测到异常|请求过于频繁|操作过于频繁|访问过于频繁|人机验证|当前网络环境存在风险|您的请求参数异常|verify you are human|unhuman|captcha/.test(lower)) {
            return 'blocked';
          }
        }
        if (/你似乎来到了没有知识存在的荒原|该问题已关闭|该回答已被删除|内容已被删除|问题已被删除|该内容暂时无法查看|抱歉，你访问的页面不存在/.test(lower)) {
          return 'unavailable';
        }
        if (!hasContent) {
          if (/安全验证|系统检测到异常|请求过于频繁|操作过于频繁|访问过于频繁|人机验证|captcha|unhuman/.test(lower)) {
            return 'blocked';
          }
          if (/登录后查看|登录知乎|扫码登录|密码登录|立即登录|请先登录|登录\/注册/.test(lower)) {
            return 'login';
          }
        }
        return '';
      }

      // ---- 微信 ----
      function wechatRoot() {
        return document.querySelector('#js_article')
          || document.querySelector('.rich_media_area_primary')
          || document.querySelector('#js_content');
      }
      function wechatBody() { return document.querySelector('#js_content'); }
      function wechatFindTarget() {
        var body = wechatBody();
        if (body && norm(body.textContent).length > 0) { return wechatRoot() || body; }
        return null;
      }
      function wechatBodyNodes(root) {
        var body = wechatBody();
        return body ? [body] : [];
      }
      function wechatExpandCandidates(root) {
        var candidates = [];
        if (!root) { return candidates; }
        var allowed = {'展开全文': 1, '显示全文': 1, '查看全文': 1, '展开阅读全文': 1};
        var nodes = root.querySelectorAll('#js_expand, a, button, [role="button"], .js_expand');
        for (var i = 0; i < nodes.length; i++) {
          var el = nodes[i];
          var label = norm(el.textContent).toLowerCase();
          if (!allowed[label]) { continue; }
          if (el.id === 'js_name' || el.id === 'activity-name') { continue; }
          candidates.push(el);
        }
        return candidates;
      }
      function wechatWall(hasContent) {
        var bodyText = norm(document.body ? (document.body.innerText || document.body.textContent) : '').slice(0, 4000);
        var lower = bodyText.toLowerCase();
        if (/请在微信客户端打开链接|使用微信扫描二维码|请使用微信扫一扫|请在微信中打开/.test(lower)) { return 'blocked'; }
        if (/环境异常|完成验证后即可继续访问|访问过于频繁|操作过于频繁|请稍后再试|验证码|当前环境异常|系统繁忙|频率过快/.test(lower)) { return 'blocked'; }
        if (/该内容已被发布者删除|此内容因违规无法查看|内容已被删除|该公众号已迁移|此内容发送失败无法查看|该内容暂时无法查看|链接已过期|参数错误|该文章已被删除|已停止访问该网页/.test(lower)) { return 'unavailable'; }
        if (!hasContent) {
          if (/请先登录|登录微信|扫码登录/.test(lower)) { return 'login'; }
        }
        return '';
      }

      var result = {
        url: location.href,
        ready: document.readyState,
        targetFound: false,
        bodyLength: 0,
        expandable: false,
        clicked: false,
        wall: '',
        anyContent: false
      };
      var root = null;
      var bodyNodes = [];
      var expandCandidates = [];
      var wallFn = null;
      var hasContent = false;
      if (cfg.site === 'x') {
        root = xFindTarget();
        state.findRoot = xFindTarget;
        bodyNodes = root ? (cfg.kind === 'xArticle' ? xArticleBodyNodes(root) : xBodyNodes(root)) : [];
        expandCandidates = root ? xExpandCandidates(root) : [];
        hasContent = xHasAnyContent();
        wallFn = function () { return xWall(hasContent); };
      } else if (cfg.site === 'zhihu') {
        root = zhihuFindTarget();
        state.findRoot = zhihuFindTarget;
        bodyNodes = root ? zhihuRichNodes(root) : [];
        expandCandidates = root ? zhihuExpandCandidates(root) : [];
        hasContent = zhihuHasAnyContent();
        wallFn = function () { return zhihuWall(hasContent); };
      } else {
        root = wechatFindTarget();
        state.findRoot = function () { return wechatRoot(); };
        bodyNodes = root ? wechatBodyNodes(root) : [];
        expandCandidates = root ? wechatExpandCandidates(root) : [];
        hasContent = !!wechatBody();
        wallFn = function () { return wechatWall(hasContent); };
      }
      result.targetFound = !!root;
      result.bodyLength = root ? textLength(bodyNodes) : 0;
      result.anyContent = hasContent;
      if (result.targetFound && result.bodyLength > 0) {
        result.expandable = hasPendingClick(expandCandidates);
        if (result.expandable && clickAllowed(expandCandidates)) {
          result.clicked = true;
        }
      }
      if (!(result.targetFound && result.bodyLength > 0)) {
        result.wall = wallFn ? wallFn() : '';
      }
      return result;
    })()
    """#
}
