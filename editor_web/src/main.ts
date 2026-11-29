import { Editor, type ChainedCommands } from '@tiptap/core';
import StarterKit from '@tiptap/starter-kit';
import Underline from '@tiptap/extension-underline';
import Link from '@tiptap/extension-link';
import Placeholder from '@tiptap/extension-placeholder';
import DOMPurify from 'dompurify';
import './style.css';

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

interface NoteContent {
  html: string;
  plainText: string;
  isDirty: boolean;
}

abstract class NoteSurface {
  protected abstract readonly el: HTMLElement;

  abstract mount(opts: InitOptions): void;
  abstract getContent(): NoteContent;

  unmount() {
    this.el.hidden = true;
  }

  setTheme(theme?: ThemeVars) {
    if (!theme) return;
    const root = document.documentElement.style;
    if (theme.bg) root.setProperty('--bg', theme.bg);
    if (theme.fg) root.setProperty('--fg', theme.fg);
    if (theme.muted) root.setProperty('--muted', theme.muted);
    if (theme.accent) root.setProperty('--accent', theme.accent);
  }

  protected postToFlutter(payload: Record<string, unknown>) {
    const bridge = (
      window as unknown as {
        YataBridge?: { postMessage: (msg: string) => void };
      }
    ).YataBridge;
    if (bridge && typeof bridge.postMessage === 'function') {
      bridge.postMessage(JSON.stringify(payload));
    }
  }

  protected sanitizeHtml(raw: string): string {
    return DOMPurify.sanitize(raw, {
      ALLOWED_URI_REGEXP:
        /^(?:(?:https?|mailto|tel):|[^a-z]|[a-z+.-]+(?:[^a-z+.-:]|$))/i,
    });
  }

  protected extractBodyContent(raw: string): string {
    if (!raw) return '';
    const match = raw.match(/<body[^>]*>([\s\S]*?)<\/body>/i);
    return match ? match[1] : raw;
  }
}

class NotePreview extends NoteSurface {
  protected readonly el = document.getElementById('preview') as HTMLDivElement;

  constructor() {
    super();

    new ResizeObserver(() => {
      if (!this.el.hidden) {
        this.postToFlutter({
          type: 'heightChanged',
          height: Math.ceil(this.el.scrollHeight),
        });
      }
    }).observe(this.el);

    this.el.addEventListener('click', (e) => {
      const target = e.target as HTMLElement | null;
      const href = target?.closest('a')?.getAttribute('href');
      if (href) {
        e.preventDefault();
        this.postToFlutter({ type: 'linkTap', url: href });
        return;
      }
      this.postToFlutter({ type: 'tapEmpty' });
    });
  }

  mount(opts: InitOptions) {
    this.setTheme(opts.theme);
    this.el.hidden = false;
    this.el.innerHTML = this.sanitizeHtml(
      this.extractBodyContent(opts.html || ''),
    );
    this.postToFlutter({
      type: 'heightChanged',
      height: Math.ceil(this.el.scrollHeight),
    });
  }

  getContent(): NoteContent {
    return {
      html: this.el.innerHTML,
      plainText: this.el.innerText,
      isDirty: false,
    };
  }
}

class NoteEditor extends NoteSurface {
  protected readonly el = document.getElementById('editor') as HTMLDivElement;

  private editor: Editor | null = null;
  private suppressChange = false;
  private isDirty = false;
  private changeTimer: number | null = null;
  private lastSelection: { from: number; to: number } | null = null;
  private lastViewportHeight =
    window.visualViewport?.height ?? window.innerHeight;
  private scrollRaf: number | null = null;
  private scrollSettleTimer: number | null = null;

  constructor() {
    super();
    const onResize = () => this.handleViewportResize();
    window.addEventListener('resize', onResize);
    window.visualViewport?.addEventListener('resize', onResize);
  }

  mount(opts: InitOptions) {
    this.setTheme(opts.theme);
    this.el.hidden = false;
    const ed = this.ensureEditor(opts.placeholder || 'Add note');
    const bodyHtml = this.extractBodyContent(opts.html || '');
    this.suppressChange = true;
    ed.commands.setContent(this.sanitizeHtml(bodyHtml), false);
    this.suppressChange = false;
    this.isDirty = false;
    this.captureSelection();
    this.emitFormatState();
  }

  override unmount() {
    this.isDirty = false;
    super.unmount();
  }

  exec(cmd: string, arg?: string) {
    if (!this.editor) return;
    if (cmd === 'focus') {
      this.editor.commands.focus('end');
      this.captureSelection();
      this.emitFormatState();
      return;
    }

    const maxPos = this.editor.state.doc.content.size;
    let chain = this.editor.chain();
    if (this.lastSelection) {
      const from = Math.max(0, Math.min(this.lastSelection.from, maxPos));
      const to = Math.max(0, Math.min(this.lastSelection.to, maxPos));
      chain = chain.setTextSelection({ from, to });
    }
    this.runCommand(chain.focus(), cmd, arg);
    this.captureSelection();
    this.emitFormatState();
    this.emitContentChangedNow();
  }

  getContent(): NoteContent {
    if (!this.editor) {
      return { html: '', plainText: '', isDirty: false };
    }
    return {
      html: this.editor.getHTML(),
      plainText: this.editor.getText({ blockSeparator: '\n' }),
      isDirty: this.isDirty,
    };
  }

  private runCommand(chain: ChainedCommands, cmd: string, arg?: string) {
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
    }
  }

  private ensureEditor(placeholder: string): Editor {
    if (this.editor) return this.editor;
    this.editor = new Editor({
      element: this.el,
      editorProps: {
        scrollMargin: { top: 16, right: 0, bottom: 24, left: 0 },
        scrollThreshold: { top: 16, right: 0, bottom: 24, left: 0 },
      },
      extensions: [
        StarterKit.configure({ heading: { levels: [1, 2] } }),
        Underline,
        Link.configure({ openOnClick: false, autolink: true }),
        Placeholder.configure({ placeholder }),
      ],
      onUpdate: () => {
        if (this.suppressChange) return;
        this.isDirty = true;
        this.captureSelection();
        this.emitFormatState();
        this.scheduleContentChanged();
      },
      onSelectionUpdate: () => {
        if (this.editor?.isFocused) {
          this.captureSelection();
        }
        this.emitFormatState();
      },
      onFocus: () => {
        this.scheduleScrollIntoView();
      },
    });
    return this.editor;
  }

  private captureSelection() {
    if (!this.editor) return;
    const { from, to } = this.editor.state.selection;
    this.lastSelection = { from, to };
  }

  private emitFormatState() {
    if (!this.editor) return;
    const headingLevel = this.editor.isActive('heading', { level: 1 })
      ? 1
      : this.editor.isActive('heading', { level: 2 })
        ? 2
        : 0;
    this.postToFlutter({
      type: 'formatState',
      state: {
        bold: this.editor.isActive('bold'),
        italic: this.editor.isActive('italic'),
        underline: this.editor.isActive('underline'),
        strike: this.editor.isActive('strike'),
        bulletList: this.editor.isActive('bulletList'),
        orderedList: this.editor.isActive('orderedList'),
        headingLevel,
        canUndo: this.editor.can().undo(),
        canRedo: this.editor.can().redo(),
        canUnlink: this.editor.isActive('link'),
      },
    });
  }

  private emitContentChangedNow() {
    if (this.changeTimer !== null) {
      window.clearTimeout(this.changeTimer);
      this.changeTimer = null;
    }
    if (!this.editor) return;
    this.postToFlutter({
      type: 'contentChanged',
      html: this.editor.getHTML(),
      plainText: this.editor.getText({ blockSeparator: '\n' }),
    });
  }

  private scheduleContentChanged() {
    if (this.changeTimer !== null) {
      window.clearTimeout(this.changeTimer);
    }
    this.changeTimer = window.setTimeout(
      () => this.emitContentChangedNow(),
      50,
    );
  }

  private scrollSelectionIntoViewIfFocused() {
    if (this.editor && !this.el.hidden && this.editor.isFocused) {
      this.editor.commands.scrollIntoView();
    }
  }

  private scheduleScrollIntoView() {
    if (this.scrollRaf !== null) {
      window.cancelAnimationFrame(this.scrollRaf);
    }
    this.scrollRaf = window.requestAnimationFrame(() => {
      this.scrollRaf = null;
      this.scrollSelectionIntoViewIfFocused();
    });
    if (this.scrollSettleTimer !== null) {
      window.clearTimeout(this.scrollSettleTimer);
    }
    this.scrollSettleTimer = window.setTimeout(() => {
      this.scrollSettleTimer = null;
      this.scrollSelectionIntoViewIfFocused();
    }, 180);
  }

  private handleViewportResize() {
    const currentHeight = window.visualViewport?.height ?? window.innerHeight;
    const shrank = currentHeight < this.lastViewportHeight;
    this.lastViewportHeight = currentHeight;
    if (!shrank || !this.editor || this.el.hidden || !this.editor.isFocused) {
      return;
    }
    this.scheduleScrollIntoView();
  }
}

let activeSurface: NoteSurface | null = null;
let previewSurface: NotePreview | null = null;
let editorSurface: NoteEditor | null = null;

const YataEditor = {
  init(opts: InitOptions = {}) {
    const editable = Boolean(opts.editable);
    document.documentElement.classList.toggle('preview-mode', !editable);
    const next: NoteSurface = editable
      ? (editorSurface ??= new NoteEditor())
      : (previewSurface ??= new NotePreview());
    if (activeSurface && activeSurface !== next) {
      activeSurface.unmount();
    }
    activeSurface = next;
    activeSurface.mount(opts);
  },

  setTheme(theme?: ThemeVars) {
    activeSurface?.setTheme(theme);
  },

  setContent(html: string, editable = true) {
    this.init({ html, editable });
  },

  exec(cmd: string, arg?: string) {
    if (activeSurface instanceof NoteEditor) {
      activeSurface.exec(cmd, arg);
    }
  },

  getContent(): NoteContent {
    return (
      activeSurface?.getContent() ?? {
        html: '',
        plainText: '',
        isDirty: false,
      }
    );
  },
};

(window as unknown as { YataEditor: typeof YataEditor }).YataEditor = YataEditor;
(
  window as unknown as {
    YataBridge?: { postMessage?: (msg: string) => void };
  }
).YataBridge?.postMessage?.(JSON.stringify({ type: 'ready' }));
