// FennecNotes markdown editor: CodeMirror 6 + markdown-it, bridged to Swift via webkit.messageHandlers.fennec
import { EditorView, keymap, placeholder, drawSelection, highlightActiveLine, ViewPlugin, Decoration, WidgetType } from '@codemirror/view';
import { EditorState, Compartment, RangeSetBuilder, StateField } from '@codemirror/state';
import { defaultKeymap, history, historyKeymap, indentWithTab, undo, redo } from '@codemirror/commands';
import { markdown, markdownLanguage } from '@codemirror/lang-markdown';
import { languages } from '@codemirror/language-data';
import { HighlightStyle, syntaxHighlighting } from '@codemirror/language';
import { tags as t } from '@lezer/highlight';
import MarkdownIt from 'markdown-it';
import taskLists from 'markdown-it-task-lists';

const post = (msg) => { try { window.webkit.messageHandlers.fennec.postMessage(msg); } catch (e) { /* not in WKWebView */ } };

const highlight = HighlightStyle.define([
  { tag: t.heading1, fontSize: '1.45em', fontWeight: '700', fontFamily: 'var(--font-display)' },
  { tag: t.heading2, fontSize: '1.25em', fontWeight: '700', fontFamily: 'var(--font-display)' },
  { tag: t.heading3, fontSize: '1.1em', fontWeight: '600' },
  { tag: [t.heading4, t.heading5, t.heading6], fontWeight: '600' },
  { tag: t.strong, fontWeight: '700' },
  { tag: t.emphasis, fontStyle: 'italic' },
  { tag: t.strikethrough, textDecoration: 'line-through' },
  { tag: [t.link, t.url], color: 'var(--accent-text)' },
  { tag: t.monospace, fontFamily: 'var(--font-mono)', color: 'var(--text-secondary)' },
  { tag: [t.processingInstruction, t.meta, t.comment], color: 'var(--text-muted)' },
  { tag: t.quote, color: 'var(--text-secondary)', fontStyle: 'italic' },
  { tag: [t.keyword, t.operator], color: 'var(--speaker-4)' },
  { tag: [t.string, t.special(t.string)], color: 'var(--speaker-3)' },
  { tag: [t.number, t.bool, t.atom], color: 'var(--speaker-2)' },
  { tag: [t.function(t.variableName), t.typeName, t.className], color: 'var(--speaker-me)' },
]);


// The app's language: MarkdownEditor.swift sets window.fennecText before this script runs.
const tr = (s) => (window.fennecText || {})[s] || s;

// --- Template blocks ("automatisch") rendered as cards -------------------------------------
const OPEN = /^<!--\s*fennec:(\w+)\s*-->\s*$/;
const CLOSE = /^<!--\s*\/fennec:(\w+)\s*-->\s*$/;

class TagWidget extends WidgetType {
  constructor(regen) { super(); this.regen = regen; }
  eq(other) { return other.regen === this.regen; }
  toDOM() {
    const wrap = document.createElement('span');
    wrap.className = 'cm-auto-tags';
    const tag = document.createElement('span');
    tag.className = 'cm-auto-tag';
    tag.textContent = tr('automatisch');
    wrap.appendChild(tag);
    if (this.regen) {
      const btn = document.createElement('button');
      btn.className = 'cm-auto-regen';
      btn.textContent = tr('Neu erzeugen');
      btn.onmousedown = (e) => { e.preventDefault(); post({ type: 'regenerate' }); };
      wrap.appendChild(btn);
    }
    return wrap;
  }
  ignoreEvent() { return true; }
}

function autoDecorations(view) {
  const builder = new RangeSetBuilder();
  const doc = view.state.doc;
  let inBlock = false;
  for (let i = 1; i <= doc.lines; i++) {
    const line = doc.line(i);
    const open = OPEN.exec(line.text);
    const close = CLOSE.exec(line.text);
    if (open && !inBlock) {
      // The heading right above the marker becomes the card's title row.
      const prev = i > 1 ? doc.line(i - 1) : null;
      const headed = prev && /^#{1,6} /.test(prev.text);
      inBlock = true;
      if (!headed) builder.add(line.from, line.from, Decoration.line({ class: 'cm-auto cm-auto-first' }));
      else builder.add(line.from, line.from, Decoration.line({ class: 'cm-auto cm-auto-marker' }));
      if (line.to > line.from) builder.add(line.from, line.to, Decoration.replace({ widget: headed ? new EmptyWidget() : new TagWidget(open[1] === 'summary') }));
      continue;
    }
    if (close && inBlock) {
      inBlock = false;
      builder.add(line.from, line.from, Decoration.line({ class: 'cm-auto cm-auto-last cm-auto-marker' }));
      if (line.to > line.from) builder.add(line.from, line.to, Decoration.replace({ widget: new EmptyWidget() }));
      continue;
    }
    if (inBlock) {
      builder.add(line.from, line.from, Decoration.line({ class: 'cm-auto' }));
      continue;
    }
    // Heading directly followed by an open marker: first row of a card, with the tag.
    if (/^#{1,6} /.test(line.text) && i < doc.lines) {
      const next = OPEN.exec(doc.line(i + 1).text);
      if (next) {
        builder.add(line.from, line.from, Decoration.line({ class: 'cm-auto cm-auto-first cm-auto-head' }));
        builder.add(line.to, line.to, Decoration.widget({ widget: new TagWidget(next[1] === 'summary'), side: 1 }));
      }
    }
  }
  return builder.finish();
}

class EmptyWidget extends WidgetType {
  eq() { return true; }
  toDOM() { return document.createElement('span'); }
}

const autoBlocks = ViewPlugin.fromClass(class {
  constructor(view) { this.decorations = autoDecorations(view); }
  update(u) { if (u.docChanged || u.viewportChanged) this.decorations = autoDecorations(u.view); }
}, { decorations: (v) => v.decorations });

// --- Images -------------------------------------------------------------------------------
// Images live in the meeting folder (images/…); the app serves them via fennec-asset:///…
const IMAGE = /!\[([^\]]*)\]\(([^)\s]+)(?:\s+"[^"]*")?\)/;

function assetURL(src) {
  if (/^(https?:|data:|fennec-asset:|file:)/i.test(src)) return src;
  return 'fennec-asset:///' + src.replace(/^\.?\//, '').split('/').map(encodeURIComponent).join('/');
}

class ImageWidget extends WidgetType {
  constructor(src, alt) { super(); this.src = src; this.alt = alt; }
  eq(other) { return other.src === this.src; }
  toDOM() {
    const wrap = document.createElement('div');
    wrap.className = 'cm-image';
    const img = document.createElement('img');
    img.src = assetURL(this.src);
    img.alt = this.alt;
    img.onerror = () => { wrap.classList.add('cm-image-missing'); wrap.textContent = tr('Bild nicht gefunden: ') + this.src; };
    wrap.appendChild(img);
    return wrap;
  }
  ignoreEvent() { return false; }
}

function imageDecorations(doc) {
  const builder = new RangeSetBuilder();
  for (let i = 1; i <= doc.lines; i++) {
    const line = doc.line(i);
    const m = IMAGE.exec(line.text);
    if (m) builder.add(line.to, line.to, Decoration.widget({ widget: new ImageWidget(m[2], m[1]), side: 1, block: true }));
  }
  return builder.finish();
}

const imagePreviews = StateField.define({
  create: (state) => imageDecorations(state.doc),
  update: (value, tr) => (tr.docChanged ? imageDecorations(tr.state.doc) : value),
  provide: (f) => EditorView.decorations.from(f),
});

let imageRequest = 0;
const pendingImages = new Map();

function sendImage(file, pos) {
  const reader = new FileReader();
  reader.onload = () => {
    const data = String(reader.result).split(',')[1] || '';
    const id = ++imageRequest;
    pendingImages.set(id, pos);
    post({ type: 'image', id, name: file.name || 'Bild', mime: file.type || 'image/png', data });
  };
  reader.readAsDataURL(file);
}

const imageInput = EditorView.domEventHandlers({
  paste(event, view) {
    const files = [...(event.clipboardData?.files || [])].filter((f) => f.type.startsWith('image/'));
    if (!files.length) return false;
    event.preventDefault();
    files.forEach((f) => sendImage(f, view.state.selection.main.head));
    return true;
  },
  drop(event, view) {
    const files = [...(event.dataTransfer?.files || [])].filter((f) => f.type.startsWith('image/'));
    if (!files.length) return false;
    event.preventDefault();
    const pos = view.posAtCoords({ x: event.clientX, y: event.clientY }) ?? view.state.selection.main.head;
    files.forEach((f) => sendImage(f, pos));
    return true;
  },
});

const baseTheme = EditorView.theme({
  '&': { height: '100%', color: 'var(--text)', backgroundColor: 'transparent', fontSize: '15px' },
  '.cm-scroller': { fontFamily: 'var(--font-sans)', lineHeight: '1.6', padding: '8px 0 80px' },
  '.cm-content': { caretColor: 'var(--accent-text)', maxWidth: '820px' },
  '.cm-cursor': { borderLeftColor: 'var(--accent-text)', borderLeftWidth: '2px' },
  '&.cm-focused': { outline: 'none' },
  '.cm-selectionBackground, &.cm-focused .cm-selectionBackground, ::selection': { backgroundColor: 'var(--surface-accent-strong) !important' },
  '.cm-activeLine': { backgroundColor: 'transparent' },
  '.cm-placeholder': { color: 'var(--text-faint)' },
  '.cm-image': { padding: '6px 0 10px' },
  '.cm-image img': { maxWidth: '100%', maxHeight: '320px', borderRadius: '8px', border: '1px solid var(--border)', display: 'block' },
  '.cm-image-missing': { fontSize: '12px', color: 'var(--text-muted)' },
  '.cm-line.cm-auto': { backgroundColor: 'var(--surface-auto)', borderLeft: '1px solid var(--border-auto)', borderRight: '1px solid var(--border-auto)', padding: '0 14px' },
  '.cm-line.cm-auto-first': { borderTop: '1px solid var(--border-auto)', borderRadius: '10px 10px 0 0', paddingTop: '10px', marginTop: '8px' },
  '.cm-line.cm-auto-last': { borderBottom: '1px solid var(--border-auto)', borderRadius: '0 0 10px 10px', marginBottom: '8px' },
  '.cm-line.cm-auto-marker': { fontSize: '0', lineHeight: '6px', height: '6px' },
  '.cm-line.cm-auto-head': { fontSize: '15px' },
  '.cm-auto-tags': { display: 'inline-flex', gap: '6px', alignItems: 'center', marginLeft: '10px', verticalAlign: 'middle' },
  '.cm-auto-tag': { fontFamily: 'var(--font-sans)', fontSize: '11px', fontWeight: '600', padding: '2px 8px', borderRadius: '999px', background: 'var(--bg-subtle)', color: 'var(--text-muted)' },
  '.cm-auto-regen': { fontFamily: 'var(--font-sans)', fontSize: '11px', padding: '2px 8px', borderRadius: '6px', border: '1px solid var(--border-strong)', background: 'var(--surface)', color: 'var(--text-secondary)', cursor: 'pointer' },
});

const editable = new Compartment();
let suppress = false;
let changeTimer = null;

const view = new EditorView({
  parent: document.getElementById('editor'),
  state: EditorState.create({
    doc: '',
    extensions: [
      history(),
      drawSelection(),
      highlightActiveLine(),
      EditorView.lineWrapping,
      markdown({ base: markdownLanguage, codeLanguages: languages }),
      syntaxHighlighting(highlight),
      autoBlocks,
      imagePreviews,
      imageInput,
      baseTheme,
      placeholder(tr('Notizen schreiben … Markdown wird unterstützt.')),
      keymap.of([indentWithTab, ...defaultKeymap, ...historyKeymap,
        { key: 'Mod-b', run: () => (wrap('**', '**'), true) },
        { key: 'Mod-i', run: () => (wrap('*', '*'), true) },
      ]),
      editable.of(EditorView.editable.of(true)),
      EditorView.updateListener.of((u) => {
        if (!u.docChanged || suppress) return;
        clearTimeout(changeTimer);
        changeTimer = setTimeout(() => post({ type: 'change', text: view.state.doc.toString() }), 250);
      }),
    ],
  }),
});

const md = new MarkdownIt({ html: false, linkify: true, breaks: false }).use(taskLists, { enabled: true });
const previewEl = document.getElementById('preview');

function renderPreview() {
  const blocks = [];
  const re = /(^#{1,6} [^\n]*\n)?<!--\s*fennec:(\w+)\s*-->\n?([\s\S]*?)<!--\s*\/fennec:\2\s*-->/gm;
  const text = view.state.doc.toString().replace(re, (m, heading, kind, body) => {
    const title = heading ? md.renderInline(heading.replace(/^#{1,6} /, '').trim()) : '';
    const regen = kind === 'summary' ? `<button class="auto-regen" data-regen="1">${tr('Neu erzeugen')}</button>` : '';
    blocks.push(`<section class="auto-block"><div class="auto-head"><span class="auto-title">${title}</span><span class="auto-tag">${tr('automatisch')}</span>${regen}</div>${md.render(body)}</section>`);
    return `\n\nFENNECBLOCK${blocks.length - 1}\n\n`;
  });
  previewEl.innerHTML = md.render(text).replace(/<p>FENNECBLOCK(\d+)<\/p>/g, (m, i) => blocks[Number(i)]);
  previewEl.querySelectorAll('img').forEach((img) => { img.src = assetURL(img.getAttribute('src') || ''); });
}
previewEl.addEventListener('click', (e) => {
  if (e.target.closest('[data-regen]')) { e.preventDefault(); post({ type: 'regenerate' }); }
});

function wrap(before, after) {
  const r = view.state.selection.main;
  const text = view.state.sliceDoc(r.from, r.to);
  view.dispatch({ changes: { from: r.from, to: r.to, insert: before + text + after },
    selection: { anchor: r.from + before.length, head: r.from + before.length + text.length } });
  view.focus();
}

function linePrefix(prefix) {
  const line = view.state.doc.lineAt(view.state.selection.main.head);
  if (line.text.startsWith(prefix)) {
    view.dispatch({ changes: { from: line.from, to: line.from + prefix.length, insert: '' } });
  } else {
    view.dispatch({ changes: { from: line.from, insert: prefix } });
  }
  view.focus();
}

function insert(text) {
  const r = view.state.selection.main;
  view.dispatch({ changes: { from: r.from, to: r.to, insert: text }, selection: { anchor: r.from + text.length } });
  view.focus();
}

// Clicks on links (including fennec://seek?t=724 transcript links) go to Swift.
document.addEventListener('click', (e) => {
  const a = e.target.closest('a');
  if (a && a.getAttribute('href')) { e.preventDefault(); post({ type: 'link', href: a.getAttribute('href') }); }
});
// Checkbox toggles in preview write back into the markdown.
previewEl.addEventListener('change', (e) => {
  if (!e.target.matches('input[type=checkbox]')) return;
  const boxes = [...previewEl.querySelectorAll('input[type=checkbox]')];
  const index = boxes.indexOf(e.target);
  let n = -1;
  const text = view.state.doc.toString().replace(/^(\s*[-*+] )\[( |x|X)\]/gm, (m, p, c) => {
    n += 1;
    return n === index ? p + (e.target.checked ? '[x]' : '[ ]') : m;
  });
  setContent(text);
  post({ type: 'change', text });
});

function setContent(text) {
  if (text === view.state.doc.toString()) return;
  suppress = true;
  const head = Math.min(view.state.selection.main.head, text.length);
  view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: text }, selection: { anchor: head } });
  suppress = false;
  if (document.body.dataset.mode === 'preview') renderPreview();
}

window.fennec = {
  setContent,
  setTheme(vars) {
    const root = document.documentElement.style;
    for (const [k, v] of Object.entries(vars)) root.setProperty('--' + k, v);
  },
  setMode(mode) {
    document.body.dataset.mode = mode;
    if (mode === 'preview') renderPreview(); else view.focus();
  },
  wrap, linePrefix, insert,
  focus() { view.focus(); },
  undo() { undo(view); view.focus(); },
  redo() { redo(view); view.focus(); },
  imageSaved(id, path, alt) {
    const pos = Math.min(pendingImages.get(id) ?? view.state.selection.main.head, view.state.doc.length);
    pendingImages.delete(id);
    const line = view.state.doc.lineAt(pos);
    const before = line.text.length && pos > line.from ? '\n' : '';
    const text = `${before}![${alt || ''}](${path})\n`;
    view.dispatch({ changes: { from: pos, insert: text }, selection: { anchor: pos + text.length } });
    view.focus();
  },
};

post({ type: 'ready' });
