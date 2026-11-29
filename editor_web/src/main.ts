import { Editor } from '@tiptap/core';
import StarterKit from '@tiptap/starter-kit';
import Underline from '@tiptap/extension-underline';
import Link from '@tiptap/extension-link';
import Placeholder from '@tiptap/extension-placeholder';
import DOMPurify from 'dompurify';

interface ThemeVars {
  bg?: string;
  fg?: string;
  muted?: string;
  accent?: string;
  isDark?: boolean;
}

interface InitOptions {
  html?: string;
  editable?: boolean;
  placeholder?: string;
  theme?: ThemeVars;
}

const styleEl = document.createElement('style');
styleEl.textContent = `
  :root {
    --bg: transparent;
    --fg: #1f1f1f;
    --muted: #6e6e6e;
    --accent: #2564cf;
  }
  * { box-sizing: border-box; }
  html, body {
    margin: 0;
    padding: 0;
    background: var(--bg);
    color: var(--fg);
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    font-size: 16px;
    line-height: 1.5;
    -webkit-tap-highlight-color: transparent;
    word-wrap: break-word;
    overflow-wrap: break-word;
  }
  html.preview-mode,
  html.preview-mode body {
    overflow: hidden;
    scrollbar-width: none;
  }
  html.preview-mode::-webkit-scrollbar,
  html.preview-mode body::-webkit-scrollbar {
    display: none;
  }
  .note-surface {
    width: 100%;
    padding: 0;
    outline: none;
  }
  .ProseMirror {
    min-height: 200px;
    padding: 10px 16px 16px;
    outline: none;
  }
  .ProseMirror p.is-editor-empty:first-child::before {
    content: attr(data-placeholder);
    float: left;
    color: var(--muted);
    pointer-events: none;
    height: 0;
  }
  .note-surface p { margin: 0 0 0.2em 0; }
  .note-surface p:last-child { margin-bottom: 0; }
  .note-surface li p { margin: 0; }
  .note-surface h1 { font-size: 20pt; font-weight: 700; line-height: 1.25; margin: 0.15em 0 0.25em 0; }
  .note-surface h2 { font-size: 17pt; font-weight: 600; line-height: 1.3; margin: 0.15em 0 0.2em 0; }
  .note-surface h1:first-child, .note-surface h2:first-child { margin-top: 0; }
  .note-surface h1:last-child, .note-surface h2:last-child { margin-bottom: 0; }
  .note-surface ul, .note-surface ol { padding-left: 1.4em; margin: 0.3em 0; }
  .note-surface a { color: var(--accent); text-decoration: underline; }
  .note-surface table { border-collapse: collapse; max-width: 100%; }
  .note-surface td, .note-surface th { border: 1px solid rgba(128,128,128,0.35); padding: 4px 8px; }
  .note-surface img { max-width: 100%; height: auto; }
`;
document.head.appendChild(styleEl);

const previewEl = document.getElementById('preview') as HTMLDivElement;
const editorEl = document.getElementById('editor') as HTMLDivElement;

let editor: Editor | null = null;
let suppressChange = false;
let changeTimer: number | null = null;
let lastSelection: { from: number; to: number } | null = null;

function postToFlutter(payload: Record<string, unknown>) {
  const bridge = (window as unknown as { YataBridge?: { postMessage: (msg: string) => void } }).YataBridge;
  if (bridge && typeof bridge.postMessage === 'function') {
    bridge.postMessage(JSON.stringify(payload));
  }
}

function applyTheme(theme?: ThemeVars) {
  if (!theme) return;
  const root = document.documentElement.style;
  if (theme.bg) root.setProperty('--bg', theme.bg);
  if (theme.fg) root.setProperty('--fg', theme.fg);
  if (theme.muted) root.setProperty('--muted', theme.muted);
  if (theme.accent) root.setProperty('--accent', theme.accent);
}

function sanitizeHtml(raw: string): string {
  return DOMPurify.sanitize(raw, {
    ALLOWED_URI_REGEXP: /^(?:(?:https?|mailto|tel):|[^a-z]|[a-z+.-]+(?:[^a-z+.-:]|$))/i,
  });
}

function extractBodyContent(raw: string): string {
  if (!raw) return '';
  const match = raw.match(/<body[^>]*>([\s\S]*?)<\/body>/i);
  return match ? match[1] : raw;
}

function captureSelection() {
  if (!editor) return;
  const { from, to } = editor.state.selection;
  lastSelection = { from, to };
}

function emitFormatState() {
  if (!editor) return;
  const headingLevel = editor.isActive('heading', { level: 1 })
    ? 1
    : editor.isActive('heading', { level: 2 })
      ? 2
      : 0;
  postToFlutter({
    type: 'formatState',
    state: {
      bold: editor.isActive('bold'),
      italic: editor.isActive('italic'),
      underline: editor.isActive('underline'),
      strike: editor.isActive('strike'),
      bulletList: editor.isActive('bulletList'),
      orderedList: editor.isActive('orderedList'),
      headingLevel,
      canUndo: editor.can().undo(),
      canRedo: editor.can().redo(),
      canUnlink: editor.isActive('link'),
    },
  });
}

function emitContentChangedNow() {
  if (changeTimer !== null) {
    window.clearTimeout(changeTimer);
    changeTimer = null;
  }
  if (!editor) return;
  postToFlutter({
    type: 'contentChanged',
    html: editor.getHTML(),
    plainText: editor.getText({ blockSeparator: '\n' }),
  });
}

function scheduleContentChanged() {
  if (changeTimer !== null) {
    window.clearTimeout(changeTimer);
  }
  changeTimer = window.setTimeout(emitContentChangedNow, 50);
}

function ensureEditor(placeholder: string) {
  if (editor) return editor;
  editor = new Editor({
    element: editorEl,
    editorProps: {
      scrollMargin: { top: 16, right: 0, bottom: 24, left: 0 },
      scrollThreshold: { top: 16, right: 0, bottom: 24, left: 0 },
    },
    extensions: [
      StarterKit.configure({
        heading: { levels: [1, 2] },
      }),
      Underline,
      Link.configure({
        openOnClick: false,
        autolink: true,
      }),
      Placeholder.configure({
        placeholder,
      }),
    ],
    onUpdate: () => {
      if (suppressChange) return;
      captureSelection();
      emitFormatState();
      scheduleContentChanged();
    },
    onSelectionUpdate: () => {
      if (editor?.isFocused) {
        captureSelection();
      }
      emitFormatState();
    },
    onFocus: () => {
      scheduleScrollIntoView();
    },
  });
  return editor;
}

let lastViewportHeight = window.visualViewport?.height ?? window.innerHeight;
let scrollRaf: number | null = null;
let scrollSettleTimer: number | null = null;

function scrollSelectionIntoViewIfFocused() {
  if (editor && !editorEl.hidden && editor.isFocused) {
    editor.commands.scrollIntoView();
  }
}

function scheduleScrollIntoView() {
  if (scrollRaf !== null) {
    window.cancelAnimationFrame(scrollRaf);
  }
  scrollRaf = window.requestAnimationFrame(() => {
    scrollRaf = null;
    scrollSelectionIntoViewIfFocused();
  });
  if (scrollSettleTimer !== null) {
    window.clearTimeout(scrollSettleTimer);
  }
  scrollSettleTimer = window.setTimeout(() => {
    scrollSettleTimer = null;
    scrollSelectionIntoViewIfFocused();
  }, 180);
}

function handleViewportResize() {
  const currentHeight = window.visualViewport?.height ?? window.innerHeight;
  const shrank = currentHeight < lastViewportHeight;
  lastViewportHeight = currentHeight;
  if (!shrank || !editor || editorEl.hidden || !editor.isFocused) return;
  scheduleScrollIntoView();
}

window.addEventListener('resize', handleViewportResize);
window.visualViewport?.addEventListener('resize', handleViewportResize);

const resizeObserver = new ResizeObserver(() => {
  if (!previewEl.hidden) {
    postToFlutter({
      type: 'heightChanged',
      height: Math.ceil(previewEl.scrollHeight),
    });
  }
});
resizeObserver.observe(previewEl);

previewEl.addEventListener('click', (e) => {
  const target = e.target as HTMLElement | null;
  const anchor = target?.closest('a');
  if (anchor && anchor.getAttribute('href')) {
    e.preventDefault();
    postToFlutter({ type: 'linkTap', url: anchor.getAttribute('href') });
    return;
  }
  postToFlutter({ type: 'tapEmpty' });
});

const YataEditor = {
  init(opts: InitOptions = {}) {
    applyTheme(opts.theme);
    const editable = Boolean(opts.editable);
    document.documentElement.classList.toggle('preview-mode', !editable);
    const bodyHtml = extractBodyContent(opts.html || '');

    if (editable) {
      previewEl.hidden = true;
      editorEl.hidden = false;
      const ed = ensureEditor(opts.placeholder || 'Add note');
      suppressChange = true;
      ed.commands.setContent(sanitizeHtml(bodyHtml), false);
      suppressChange = false;
      captureSelection();
      emitFormatState();
    } else {
      editorEl.hidden = true;
      previewEl.hidden = false;
      previewEl.innerHTML = sanitizeHtml(bodyHtml);
      postToFlutter({
        type: 'heightChanged',
        height: Math.ceil(previewEl.scrollHeight),
      });
    }
  },

  setTheme(theme: ThemeVars) {
    applyTheme(theme);
  },

  setContent(html: string, editable = true) {
    this.init({ html, editable });
  },

  exec(cmd: string, arg?: string) {
    if (!editor) return;
    const maxPos = editor.state.doc.content.size;
    let chain = editor.chain();
    if (lastSelection) {
      const from = Math.max(0, Math.min(lastSelection.from, maxPos));
      const to = Math.max(0, Math.min(lastSelection.to, maxPos));
      chain = chain.setTextSelection({ from, to });
    }
    chain = chain.focus();
    switch (cmd) {
      case 'bold':
        chain.toggleBold().run();
        break;
      case 'italic':
        chain.toggleItalic().run();
        break;
      case 'underline':
        chain.toggleUnderline().run();
        break;
      case 'strike':
        chain.toggleStrike().run();
        break;
      case 'bulletList':
        chain.toggleBulletList().run();
        break;
      case 'orderedList':
        chain.toggleOrderedList().run();
        break;
      case 'heading1':
        chain.toggleHeading({ level: 1 }).run();
        break;
      case 'heading2':
        chain.toggleHeading({ level: 2 }).run();
        break;
      case 'paragraph':
        chain.setParagraph().run();
        break;
      case 'setLink':
        if (arg) chain.setLink({ href: arg }).run();
        break;
      case 'unsetLink':
        chain.unsetLink().run();
        break;
      case 'undo':
        chain.undo().run();
        break;
      case 'redo':
        chain.redo().run();
        break;
      case 'focus':
        editor.commands.focus('end');
        break;
    }
    captureSelection();
    emitFormatState();
    if (cmd !== 'focus') {
      emitContentChangedNow();
    }
  },

  getContent() {
    if (!editor) {
      return { html: previewEl.innerHTML, plainText: previewEl.innerText };
    }
    return {
      html: editor.getHTML(),
      plainText: editor.getText({ blockSeparator: '\n' }),
    };
  },
};

(window as unknown as { YataEditor: typeof YataEditor }).YataEditor = YataEditor;
postToFlutter({ type: 'ready' });
