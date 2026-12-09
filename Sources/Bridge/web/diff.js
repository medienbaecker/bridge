/**
 * Renders unified diffs: `git diff`, `git show`, `git log -p`, `format-patch`,
 * `diff -u`, or bare `-`/`+` lines. Lines that are not part of the diff are kept
 * and shown as such. Changed words are marked where a removed and an added line
 * really pair up, and a long changed line is shown once with its changes inline
 * and its unchanged stretches folded.
 */
const BridgeDiff = (() => {
  // ---- parsing

  const hunkHeader = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@ ?(.*)$/;
  const combinedHeader = /^(@{3,}) (.*?) \1 ?(.*)$/;
  const commitLine = /^commit ([0-9a-f]{7,64})\b/;
  const mailbox = /^From ([0-9a-f]{40}) /;

  function unquote(path) {
    if (!path.startsWith('"')) return path;
    try { return JSON.parse(path); } catch { return path.slice(1, -1); }
  }

  function stripPrefix(path) {
    path = unquote(path.split('\t')[0].trim());
    if (path === '/dev/null') return null;
    return path.replace(/^[abciow12]\//, '');
  }

  function gitPaths(rest) {
    const quoted = /^"((?:[^"\\]|\\.)*)" "((?:[^"\\]|\\.)*)"$/.exec(rest);
    if (quoted) return [stripPrefix(`"${quoted[1]}"`), stripPrefix(`"${quoted[2]}"`)];
    const half = (rest.length - 1) / 2;
    if (Number.isInteger(half) && rest.slice(0, half) === rest.slice(half + 1)) return [rest.slice(0, half), rest.slice(half + 1)].map((path) => path.replace(/^[a-z]\//, ''));
    const split = rest.lastIndexOf(' b/');
    return split > 0 ? [stripPrefix(rest.slice(0, split)), stripPrefix(rest.slice(split + 1))] : [rest, rest];
  }

  function decodeHeader(text) {
    return text.replace(/(=\?[^?]+\?[QqBb]\?[^?]*\?=)\s+(?==\?)/g, '$1').replace(/=\?([^?]+)\?([QqBb])\?([^?]*)\?=/g, (word, charset, encoding, data) => {
      const bytes = encoding.toUpperCase() === 'B'
        ? Uint8Array.from(atob(data), (c) => c.charCodeAt(0))
        : Uint8Array.from(data.replace(/_/g, ' ').replace(/=([0-9A-Fa-f]{2})/g, (_, hex) => String.fromCharCode(parseInt(hex, 16))), (c) => c.charCodeAt(0));
      try { return new TextDecoder(charset).decode(bytes); } catch { return word; }
    });
  }

  function newFile(oldPath, newPath) {
    return { type: 'file', oldPath, newPath, status: 'modified', badges: [], binary: false, hunks: [] };
  }

  function parse(text) {
    const lines = text.replace(/\r\n/g, '\n').split('\n');
    if (lines.at(-1) === '') lines.pop();
    const blocks = [];
    let file = null;
    let hunk = null;
    let left = 0;
    let right = 0;
    let parents = 0;
    let commit = null;
    let stray = null;

    const keep = (line) => {
      if (!stray) { stray = { type: 'text', lines: [] }; blocks.push(stray); }
      stray.lines.push(line);
    };
    const startFile = (oldPath, newPath) => {
      file = newFile(oldPath, newPath);
      hunk = null;
      stray = null;
      commit = null;
      blocks.push(file);
    };

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];

      if (hunk && (left > 0 || right > 0)) {
        const prefix = parents ? line.slice(0, parents) : line[0] ?? ' ';
        if (parents && /^[ +-]+$/.test(prefix) && prefix.length === parents) {
          const type = prefix.includes('+') ? '+' : prefix.includes('-') ? '-' : ' ';
          hunk.lines.push({ type, text: line.slice(parents), prefix });
          if (type !== '-') right--;
          if (type !== '+') left--;
          continue;
        }
        if (!parents && (prefix === ' ' || prefix === '-' || prefix === '+' || line === '')) {
          const type = line === '' ? ' ' : prefix;
          hunk.lines.push({ type, text: line.slice(1) });
          if (type !== '+') left--;
          if (type !== '-') right--;
          continue;
        }
        if (line.startsWith('\\')) { if (hunk.lines.length) hunk.lines.at(-1).noNewline = true; continue; }
        hunk = null;
      }
      if (hunk && line.startsWith('\\')) { if (hunk.lines.length) hunk.lines.at(-1).noNewline = true; continue; }
      if (hunk && !parents && /^[+-]/.test(line) && !/^(\+\+\+|---) /.test(line) && line !== '-- ') {
        hunk.lines.push({ type: line[0], text: line.slice(1) });
        continue;
      }
      hunk = null;

      let m;
      if (line.startsWith('diff --git ')) {
        startFile(...gitPaths(line.slice(11)));
        parents = 0;
        continue;
      }
      if ((m = /^diff (?:-\S+ )*(\S+) (\S+)$/.exec(line)) && !line.startsWith('diff --cc ') && !line.startsWith('diff --combined ')) {
        startFile(m[1], m[2]);
        parents = 0;
        continue;
      }
      if ((m = /^diff --(?:cc|combined) (.+)$/.exec(line))) {
        startFile(unquote(m[1]), unquote(m[1]));
        file.badges.push('merge');
        continue;
      }
      if (file && !file.hunks.length) {
        if ((m = /^(old|new) mode (\d+)$/.exec(line))) { file[m[1] + 'Mode'] = m[2]; continue; }
        if ((m = /^new file mode (\d+)$/.exec(line))) { file.status = 'added'; file.newMode = m[1]; continue; }
        if ((m = /^deleted file mode (\d+)$/.exec(line))) { file.status = 'deleted'; file.oldMode = m[1]; continue; }
        if ((m = /^(rename|copy) from (.+)$/.exec(line))) { file.status = m[1] === 'rename' ? 'renamed' : 'copied'; file.oldPath = unquote(m[2]); continue; }
        if ((m = /^(rename|copy) to (.+)$/.exec(line))) { file.newPath = unquote(m[2]); continue; }
        if (/^(similarity|dissimilarity) index \d+%$/.test(line) || /^index [0-9a-f]+(,[0-9a-f]+)*\.\.[0-9a-f]+/.test(line) || /^mode \d+(,\d+)*\.\.\d+$/.test(line)) continue;
        if (/^Binary files .* differ$/.test(line)) { file.binary = true; continue; }
        if (line === 'GIT binary patch') {
          file.binary = true;
          while (i + 1 < lines.length && (lines[i + 1] === '' || /^(literal|delta) \d+$/.test(lines[i + 1]) || /^[A-Za-z][!-~]*$/.test(lines[i + 1]))) i++;
          continue;
        }
      }
      if (line.startsWith('--- ') && lines[i + 1]?.startsWith('+++ ')) {
        const oldPath = stripPrefix(line.slice(4));
        const newPath = stripPrefix(lines[i + 1].slice(4));
        if (!file || file.hunks.length) startFile(oldPath, newPath);
        if (oldPath === null) file.status = 'added';
        if (newPath === null) file.status = 'deleted';
        file.oldPath = oldPath ?? newPath;
        file.newPath = newPath ?? oldPath;
        i++;
        continue;
      }
      if ((m = hunkHeader.exec(line))) {
        if (!file) startFile(null, null);
        hunk = { oldStart: +m[1], oldCount: m[2] === undefined ? 1 : +m[2], newStart: +m[3], newCount: m[4] === undefined ? 1 : +m[4], context: m[5], lines: [] };
        left = hunk.oldCount;
        right = hunk.newCount;
        parents = 0;
        file.hunks.push(hunk);
        stray = null;
        continue;
      }
      if (file && (m = combinedHeader.exec(line))) {
        const ranges = m[2].split(' ');
        const last = /^\+(\d+)(?:,(\d+))?$/.exec(ranges.at(-1) ?? '');
        if (last) {
          parents = m[1].length - 1;
          hunk = { oldStart: 0, oldCount: 0, newStart: +last[1], newCount: last[2] === undefined ? 1 : +last[2], context: m[3], lines: [], combined: true };
          left = 0;
          right = hunk.newCount;
          file.hunks.push(hunk);
          stray = null;
          continue;
        }
      }
      if ((m = commitLine.exec(line)) || (m = mailbox.exec(line))) {
        commit = { type: 'commit', hash: m[1], fields: {}, message: [], mail: line.startsWith('From ') };
        blocks.push(commit);
        file = null;
        stray = null;
        let j = i + 1;
        let field = null;
        for (; j < lines.length && lines[j] !== ''; j++) {
          const header = /^([A-Za-z-]+):\s*(.*)$/.exec(lines[j]);
          if (header) { field = header[1].toLowerCase(); commit.fields[field] = header[2]; }
          else if (field && /^\s/.test(lines[j])) commit.fields[field] += ' ' + lines[j].trim();
        }
        if (commit.mail) for (const key of ['from', 'subject']) if (commit.fields[key]) commit.fields[key] = decodeHeader(commit.fields[key]);
        if (commit.mail) {
          for (j++; j < lines.length && lines[j] !== '---' && !lines[j].startsWith('diff --git '); j++) commit.message.push(lines[j]);
          if (lines[j] === '---') j++;
          commit.subject = (commit.fields.subject || '').replace(/^\[PATCH[^\]]*\]\s*/, '');
        } else {
          for (j++; j < lines.length && (lines[j].startsWith('    ') || lines[j] === '' && lines[j + 1]?.startsWith('    ')); j++) commit.message.push(lines[j].slice(4));
          while (lines[j] === '') j++;
          commit.subject = commit.message.shift() || '';
        }
        while (commit.message[0] === '') commit.message.shift();
        while (commit.message.at(-1) === '') commit.message.pop();
        i = j - 1;
        continue;
      }
      if (commit && !file && /^ .+\|\s+(\d+ ?[+-]*|Bin .*)$|^ \d+ files? changed|^ (create|delete) mode \d+ |^ mode change \d+ => \d+ |^ (rename|copy) .* \(\d+%\)$/.test(line)) continue;
      if (line === '-- ' && blocks.some((block) => block.type === 'commit' && block.mail)) { i++; continue; }
      if (file && !file.hunks.length && line === '') continue;
      keep(line);
    }

    const diffs = blocks.filter((block) => block.type === 'file');
    if (!diffs.length) {
      const text = blocks.find((block) => block.type === 'text');
      if (text && text.lines.some((l) => /^[+-]/.test(l))) return [{ ...newFile(null, null), bare: true, hunks: [{ lines: text.lines.map((l) => ({ type: /^[+-]/.test(l) ? l[0] : ' ', text: /^[ +-]/.test(l) ? l.slice(1) : l })) }] }];
    }
    return blocks;
  }

  // ---- words

  const tokenPattern = /[\p{L}\p{N}_]+|\s+|[^\p{L}\p{N}_\s]/gu;
  const tokenize = (text) => text.match(tokenPattern) || [];
  const blank = (token) => !token.trim();

  function diffTokens(before, after, limit) {
    let start = 0;
    while (start < before.length && start < after.length && before[start] === after[start]) start++;
    let endBefore = before.length;
    let endAfter = after.length;
    while (endBefore > start && endAfter > start && before[endBefore - 1] === after[endAfter - 1]) { endBefore--; endAfter--; }
    const oldTokens = before.slice(start, endBefore);
    const newTokens = after.slice(start, endAfter);
    const oldLength = oldTokens.length;
    const newLength = newTokens.length;
    const most = Math.min(oldLength + newLength, limit);
    const offset = most + 1;
    const reach = new Int32Array(2 * most + 3);
    const trace = [];
    let found = oldLength === 0 && newLength === 0;
    for (let edits = 0; edits <= most && !found; edits++) {
      trace.push(reach.slice());
      for (let diagonal = -edits; diagonal <= edits; diagonal += 2) {
        const down = diagonal === -edits || (diagonal !== edits && reach[offset + diagonal - 1] < reach[offset + diagonal + 1]);
        let x = down ? reach[offset + diagonal + 1] : reach[offset + diagonal - 1] + 1;
        let y = x - diagonal;
        while (x < oldLength && y < newLength && oldTokens[x] === newTokens[y]) { x++; y++; }
        reach[offset + diagonal] = x;
        if (x >= oldLength && y >= newLength) { found = true; break; }
      }
    }
    if (!found) return null;
    const steps = [];
    let x = oldLength;
    let y = newLength;
    for (let edits = trace.length - 1; edits >= 0 && (x > 0 || y > 0); edits--) {
      const previous = trace[edits];
      const diagonal = x - y;
      const down = diagonal === -edits || (diagonal !== edits && previous[offset + diagonal - 1] < previous[offset + diagonal + 1]);
      const fromDiagonal = down ? diagonal + 1 : diagonal - 1;
      const fromX = edits === 0 ? 0 : previous[offset + fromDiagonal];
      const fromY = fromX - fromDiagonal;
      while (x > fromX && y > fromY) { y--; steps.push(['=', oldTokens[--x]]); }
      if (edits === 0) break;
      if (down) steps.push(['+', newTokens[--y]]); else steps.push(['-', oldTokens[--x]]);
    }
    steps.reverse();
    const parts = [];
    const push = (type, token) => {
      if (parts.length && parts.at(-1)[0] === type) parts.at(-1)[1].push(token); else parts.push([type, [token]]);
    };
    for (const token of before.slice(0, start)) push('=', token);
    for (const [type, token] of steps) push(type, token);
    for (const token of before.slice(endBefore)) push('=', token);
    return parts;
  }

  function smooth(parts) {
    const out = [];
    for (let i = 0; i < parts.length; i++) {
      const [type, tokens] = parts[i];
      const island = type === '=' && i > 0 && i < parts.length - 1 && (tokens.every(blank) || tokens.join('').length <= 2 && tokens.every((t) => !/[\p{L}\p{N}]/u.test(t)));
      if (island) { out.push(['-', tokens], ['+', tokens]); continue; }
      out.push([type, tokens]);
    }
    const merged = [];
    for (let i = 0; i < out.length; i++) {
      if (out[i][0] === '=') { merged.push(out[i]); continue; }
      const removed = [];
      const added = [];
      for (; i < out.length && out[i][0] !== '='; i++) (out[i][0] === '-' ? removed : added).push(...out[i][1]);
      i--;
      if (removed.length) merged.push(['-', removed]);
      if (added.length) merged.push(['+', added]);
    }
    return merged;
  }

  function weight(tokens) {
    let n = 0;
    for (const token of tokens) if (!blank(token)) n += token.length;
    return n;
  }

  function distance(parts) {
    let changed = 0;
    let same = 0;
    for (const [type, tokens] of parts) if (type === '=') same += 2 * weight(tokens); else changed += weight(tokens);
    return changed + same ? changed / (changed + same) : 0;
  }

  const editLimit = 600;
  const pairingWindow = 16;
  const maximumDistance = 0.6;

  function wordParts(oldText, newText) {
    const parts = diffTokens(tokenize(oldText), tokenize(newText), editLimit);
    return parts && smooth(parts);
  }

  function counts(text) {
    const tally = new Map();
    for (const token of tokenize(text)) if (!blank(token)) tally.set(token, (tally.get(token) || 0) + token.length);
    return tally;
  }

  function closeEnough(oldCounts, newCounts) {
    let total = 0;
    let common = 0;
    for (const [token, length] of oldCounts) { total += length; common += Math.min(length, newCounts.get(token) || 0); }
    for (const length of newCounts.values()) total += length;
    return !total || (total - 2 * common) / total <= maximumDistance;
  }

  function pair(removed, added) {
    const pairs = [];
    const oldCounts = removed.map((line) => counts(line.text));
    const newCounts = added.map((line) => counts(line.text));
    let from = 0;
    for (let i = 0; i < removed.length; i++) {
      for (let j = from; j < added.length && j < from + pairingWindow; j++) {
        if (!closeEnough(oldCounts[i], newCounts[j])) continue;
        const parts = wordParts(removed[i].text, added[j].text);
        if (!parts || distance(parts) > maximumDistance) continue;
        pairs.push([i, j, parts]);
        from = j + 1;
        break;
      }
    }
    return pairs;
  }

  // ---- syntax

  const languages = { php: 'php', js: 'javascript', mjs: 'javascript', cjs: 'javascript', jsx: 'javascript', ts: 'javascript', tsx: 'javascript', vue: 'markup', css: 'css', scss: 'css', html: 'markup', htm: 'markup', xml: 'markup', svg: 'markup', json: 'json', yml: 'yaml', yaml: 'yaml', sh: 'bash', bash: 'bash', zsh: 'bash' };
  const proseExtensions = new Set(['md', 'markdown', 'mdx', 'txt', 'text', 'rst']);

  function extension(path) {
    const match = /\.([A-Za-z0-9]+)$/.exec(path || '');
    return match ? match[1].toLowerCase() : '';
  }

  function grammar(path) {
    const name = languages[extension(path)];
    return name && typeof Prism !== 'undefined' ? Prism.languages[name] : null;
  }

  function syntaxLines(text, language) {
    const lines = [[]];
    const walk = (tokens, classes) => {
      for (const token of tokens) {
        if (typeof token === 'string') {
          token.split('\n').forEach((piece, index) => {
            if (index) lines.push([]);
            if (piece) lines.at(-1).push([piece, classes]);
          });
        } else {
          const alias = token.alias ? [].concat(token.alias) : [];
          const own = ['token', token.type, ...alias].join(' ');
          walk(Array.isArray(token.content) ? token.content : [token.content], classes ? classes + ' ' + own : own);
        }
      }
    };
    walk(Prism.tokenize(text, language), '');
    return lines;
  }

  function highlightSides(file) {
    const language = grammar(file.newPath || file.oldPath);
    if (!language || file.hunks.some((hunk) => hunk.lines.some((line) => line.text.length > 1000))) return;
    for (const hunk of file.hunks) {
      const sides = { old: [], new: [] };
      for (const line of hunk.lines) {
        if (line.type !== '+') sides.old.push(line);
        if (line.type !== '-') sides.new.push(line);
      }
      for (const side of ['old', 'new']) {
        const runs = syntaxLines(sides[side].map((l) => l.text).join('\n'), language);
        sides[side].forEach((line, index) => { line[side] = runs[index]; });
      }
    }
  }

  // ---- markup

  const escapeHTML = (text) => text.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
  const count = (n) => n.toLocaleString('en-US');

  function paint(text, runs, marks) {
    runs = runs && runs.length ? runs : [[text, '']];
    let html = '';
    let position = 0;
    let markIndex = 0;
    for (const [piece, classes] of runs) {
      let offset = 0;
      while (offset < piece.length) {
        while (markIndex < marks.length && marks[markIndex][1] <= position) markIndex++;
        const mark = marks[markIndex];
        let end = piece.length;
        let inside = false;
        if (mark) {
          if (mark[0] <= position) { inside = true; end = Math.min(end, offset + mark[1] - position); }
          else end = Math.min(end, offset + mark[0] - position);
        }
        const chunk = escapeHTML(piece.slice(offset, end));
        const styled = classes ? `<span class="${classes}">${chunk}</span>` : chunk;
        html += inside ? `<${mark[2]}>${styled}</${mark[2]}>` : styled;
        position += end - offset;
        offset = end;
      }
    }
    return html;
  }

  function marksFor(parts, side) {
    const marks = [];
    let position = 0;
    const tag = side === 'old' ? 'del' : 'ins';
    for (const [type, tokens] of parts) {
      if (type === '=' || type === (side === 'old' ? '-' : '+')) {
        const text = tokens.join('');
        const lead = text.length - text.trimStart().length;
        const trail = text.length - text.trimEnd().length;
        if (type !== '=') marks.push(lead < text.length ? [position + lead, position + text.length - trail, tag] : [position, position + text.length, tag]);
        position += text.length;
      }
    }
    return marks;
  }

  const foldAt = 160;
  const foldKeep = 60;

  function fold(text) {
    if (text.length <= foldAt) return escapeHTML(text);
    const head = nearSpace(text, foldKeep, 1);
    const tail = nearSpace(text, text.length - foldKeep, -1);
    return foldHTML(text.slice(0, head), text.slice(head, tail), text.slice(tail));
  }

  function foldHTML(before, hidden, after) {
    return `${escapeHTML(before)}<button type="button" class="bridge-diff-fold" aria-label="Show ${count(hidden.length)} unchanged characters">⋯ ${count(hidden.length)}</button><span class="bridge-diff-folded" tabindex="-1" hidden>${escapeHTML(hidden)}</span>${escapeHTML(after)}`;
  }

  function inline(parts) {
    let html = '';
    parts.forEach(([type, tokens], index) => {
      const text = tokens.join('');
      if (type !== '=') {
        const [, lead, core, trail] = /^(\s*)([\s\S]*?)(\s*)$/.exec(text);
        const tag = type === '-' ? 'del' : 'ins';
        html += core ? `${escapeHTML(lead)}<${tag}>${escapeHTML(core)}</${tag}>${escapeHTML(trail)}` : `<${tag}>${escapeHTML(text)}</${tag}>`;
        return;
      }
      const head = index === 0 ? 0 : foldKeep;
      const tail = index === parts.length - 1 ? 0 : foldKeep;
      if (text.length <= head + tail + 40) { html += escapeHTML(text); return; }
      const cutStart = head ? nearSpace(text, head, 1) : 0;
      const cutEnd = tail ? nearSpace(text, text.length - tail, -1) : text.length;
      html += foldHTML(text.slice(0, cutStart), text.slice(cutStart, cutEnd), text.slice(cutEnd));
    });
    return html;
  }

  function nearSpace(text, at, direction) {
    for (let step = 0; step < 24; step++) {
      const index = at + step * direction;
      if (text[index] === ' ' || text[index] === ',') return direction > 0 ? index + 1 : index;
    }
    return at;
  }

  function row(type, oldNumber, newNumber, html, extra = '') {
    const sign = { '-': 'del', '+': 'add', ' ': 'same', '±': 'both' }[type];
    return `<div class="bridge-diff-line" data-type="${sign}"${oldNumber ? ` data-old="${oldNumber}"` : ''}${newNumber ? ` data-new="${newNumber}"` : ''}><span class="bridge-diff-text">${html || '<br>'}${extra}</span></div>`;
  }

  const badge = (text) => `<span class="bridge-diff-eof">${text}</span>`;
  const noNewline = badge('no newline at end');
  const longLine = 200;

  function renderHunk(hunk, file) {
    const showOld = !file.bare && !hunk.combined;
    const showNew = !file.bare;
    const oldEnds = hunk.lines.some((line) => line.noNewline && line.type === '-');
    const newEnds = hunk.lines.some((line) => line.noNewline && line.type === '+');
    const end = (line) => (line.noNewline && (line.type === '-' ? !newEnds : line.type === '+' && !oldEnds) ? noNewline : '');
    let html = '';
    let oldNumber = hunk.oldStart;
    let newNumber = hunk.newStart;
    const lines = hunk.lines;
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (line.type === ' ') {
        const text = line.text.length > foldAt ? fold(line.text) : paint(line.text, line.new, []);
        html += row(' ', showOld && oldNumber, showNew && newNumber, text, end(line));
        oldNumber++;
        newNumber++;
        continue;
      }
      const removed = [];
      const added = [];
      for (; i < lines.length && lines[i].type === '-'; i++) removed.push(lines[i]);
      for (; i < lines.length && lines[i].type === '+'; i++) added.push(lines[i]);
      i--;
      const pairs = removed.length && added.length ? pair(removed, added) : [];
      const marks = new Map();
      const segments = [];
      let removedStart = 0;
      let addedStart = 0;
      for (const [removedIndex, addedIndex, parts] of pairs) {
        const oldLine = removed[removedIndex];
        const newLine = added[addedIndex];
        const same = oldLine.text === newLine.text;
        if (!same && Math.max(oldLine.text.length, newLine.text.length) <= longLine) {
          marks.set(oldLine, marksFor(parts, 'old'));
          marks.set(newLine, marksFor(parts, 'new'));
          continue;
        }
        segments.push([removedStart, removedIndex, addedStart, addedIndex]);
        const oldAt = showOld && oldNumber + removedIndex;
        const newAt = showNew && newNumber + addedIndex;
        const emit = same
          ? row(' ', oldAt, newAt, oldLine.text.length > foldAt ? fold(oldLine.text) : paint(oldLine.text, newLine.new, []), oldLine.noNewline === newLine.noNewline ? '' : badge(oldLine.noNewline ? 'newline added' : 'newline removed'))
          : row('±', oldAt, newAt, inline(parts), end(oldLine) || end(newLine));
        segments.push(emit);
        removedStart = removedIndex + 1;
        addedStart = addedIndex + 1;
      }
      segments.push([removedStart, removed.length, addedStart, added.length]);
      for (const segment of segments) {
        if (typeof segment === 'string') { html += segment; continue; }
        const [removedFrom, removedTo, addedFrom, addedTo] = segment;
        for (let index = removedFrom; index < removedTo; index++) {
          const line = removed[index];
          html += row('-', showOld && oldNumber + index, null, paint(line.text, line.old, marks.get(line) || []), end(line));
        }
        for (let index = addedFrom; index < addedTo; index++) {
          const line = added[index];
          html += row('+', null, showNew && newNumber + index, paint(line.text, line.new, marks.get(line) || []), end(line));
        }
      }
      oldNumber += removed.length;
      newNumber += added.length;
    }
    return html;
  }

  function stats(file) {
    let added = 0;
    let removed = 0;
    for (const hunk of file.hunks) for (const line of hunk.lines) {
      if (line.type === '+') added++;
      if (line.type === '-') removed++;
    }
    return { added, removed };
  }

  const modeNames = { '100755': 'executable', '100644': 'regular', '120000': 'symlink', '160000': 'submodule' };

  function badges(file) {
    const out = [];
    if (file.status === 'added') out.push('new');
    if (file.status === 'deleted') out.push('deleted');
    if (file.status === 'renamed') out.push('renamed');
    if (file.status === 'copied') out.push('copied');
    if (file.binary) out.push('binary');
    if (file.oldMode && file.newMode && file.oldMode !== file.newMode) {
      out.push(file.newMode === '100755' ? 'now executable' : file.oldMode === '100755' ? 'no longer executable' : `mode ${modeNames[file.newMode] || file.newMode}`);
    }
    return out.concat(file.badges);
  }

  function renderFile(file) {
    const { added, removed } = stats(file);
    const path = file.newPath || file.oldPath;
    const prose = proseExtensions.has(extension(path));
    highlightSides(file);
    let body = '';
    for (const hunk of file.hunks) {
      if (!file.bare && (hunk.newStart > 1 || hunk.oldStart > 1 || hunk.context)) body += `<div class="bridge-diff-hunk">${escapeHTML(hunk.context || '')}</div>`;
      body += renderHunk(hunk, file);
    }
    if (!file.hunks.length) {
      const why = file.binary ? 'Binary file, not shown'
        : file.status === 'renamed' ? 'Renamed without changes'
        : file.status === 'copied' ? 'Copied without changes'
        : file.oldMode !== file.newMode ? 'Only the mode changed'
        : file.status === 'added' ? 'Empty file'
        : 'No changes shown';
      body = `<div class="bridge-diff-empty">${why}</div>`;
    }
    if (file.bare) return `<div class="bridge-diff-file bridge-diff-bare${prose ? ' bridge-diff-prose' : ''}">${body}</div>`;
    const moved = file.oldPath && file.newPath && file.oldPath !== file.newPath;
    const name = moved ? `<span class="bridge-diff-from">${escapeHTML(file.oldPath)} →</span> ${escapeHTML(file.newPath)}` : escapeHTML(path || 'Untitled');
    const tags = badges(file).map((name) => `<span class="bridge-diff-badge">${escapeHTML(name)}</span>`).join('');
    const numbers = added || removed ? `<span class="bridge-diff-count" aria-label="${count(added)} added, ${count(removed)} removed"><ins>+${count(added)}</ins> <del>−${count(removed)}</del></span>` : '';
    const last = Math.max(0, ...file.hunks.map((hunk) => Math.max(hunk.oldStart + hunk.oldCount, hunk.newStart + hunk.newCount)));
    return `<details class="bridge-diff-file${prose ? ' bridge-diff-prose' : ''}" style="--diff-number: ${String(last).length + 2}ch" open><summary><span class="bridge-diff-path">${name}</span>${tags}${numbers}</summary>${body}</details>`;
  }

  function renderCommit(commit) {
    const author = (commit.fields.author || commit.fields.from || '').replace(/\s*<[^>]*>/, '');
    const date = commit.fields.date || commit.fields.authordate || '';
    const message = commit.message.length ? `<div class="bridge-diff-message">${escapeHTML(commit.message.join('\n'))}</div>` : '';
    const meta = [author, date, commit.hash.slice(0, 7)].filter(Boolean).map(escapeHTML).join(' · ');
    return `<header class="bridge-diff-commit"><strong>${escapeHTML(commit.subject || commit.hash.slice(0, 7))}</strong>${message}<small>${meta}</small></header>`;
  }

  function renderText(block, label) {
    while (block.lines.length && block.lines.at(-1) === '') block.lines.pop();
    while (block.lines.length && block.lines[0] === '') block.lines.shift();
    if (!block.lines.length) return '';
    label = label ? `<small>${label}</small>` : '';
    return `<div class="bridge-diff-other">${label}<pre>${escapeHTML(block.lines.join('\n'))}</pre></div>`;
  }

  function render(text) {
    const blocks = parse(text);
    const files = blocks.filter((block) => block.type === 'file');
    let html = '';
    if (files.length > 1 && !blocks.some((block) => block.type === 'commit')) {
      let added = 0;
      let removed = 0;
      for (const file of files) { const fileStats = stats(file); added += fileStats.added; removed += fileStats.removed; }
      html += `<p class="bridge-diff-summary">${files.length} files · <span aria-label="${count(added)} added, ${count(removed)} removed"><ins>+${count(added)}</ins> <del>−${count(removed)}</del></span></p>`;
    }
    const first = blocks.indexOf(files[0]);
    const last = blocks.indexOf(files.at(-1));
    blocks.forEach((block, index) => {
      if (block.type === 'commit') html += renderCommit(block);
      else if (block.type === 'file') html += renderFile(block);
      else html += renderText(block, !files.length ? '' : index < first ? 'Before the diff' : index > last ? 'After the diff' : '');
    });
    return html;
  }

  function reveal(event) {
    const button = event.target.closest?.('.bridge-diff-fold');
    if (!button) return;
    event.preventDefault();
    event.stopPropagation();
    const hidden = button.nextElementSibling;
    hidden.hidden = false;
    if (document.activeElement === button) hidden.focus();
    button.remove();
  }

  return { render, reveal };
})();
