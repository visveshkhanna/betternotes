'use client';
import {
  Check, ChevronDown, ChevronLeft, CircleDashed, Columns2, Eye, Folder, type LucideIcon, NotebookText, PanelLeft, Pencil, Pin, Search,
  SquarePen, Tag, Trash2, X,
} from 'lucide-react';
import { type ComponentProps, type ComponentType, type KeyboardEvent, lazy, type ReactNode, Suspense, useEffect, useId, useRef, useState } from 'react';
import { countTasks, pieces, plain, styleLines, toggleTask } from '@/lib/demo/markdown';
import { cleanTags, excerpt, firstNotes, inOrder, isIn, type Note, parseSearch, type Place, type Status, search, statuses } from '@/lib/demo/notes';
import type { Editor as EditorType } from './editor';
import './demo.css';

const Preview = lazy(() => import('./preview'));

type Mode = 'write' | 'both' | 'read';
const modes: [Mode, string, LucideIcon][] = [
  ['write', 'Editor', Pencil],
  ['both', 'Editor and preview side by side', Columns2],
  ['read', 'Preview', Eye],
];

const isSame = (a: Place, b: Place) => a.kind === b.kind && ('name' in a ? a.name : '') === ('name' in b ? b.name : '');
const NOTE_TYPE = 'application/x-betternotes';

/** A working copy of the app's window. Everything happens on the page: nothing is stored or sent. */
export function Demo() {
  const [round, setRound] = useState(0);
  return (
    <div className="not-prose">
      <DemoWindow key={round} />
      <p className="mt-6 text-center text-sm text-fd-muted-foreground">
        Go ahead, try it. This copy runs on this page, and nothing you write is saved or sent.{' '}
        <button type="button" onClick={() => setRound(round + 1)} className="font-medium text-fd-foreground underline decoration-fd-border underline-offset-4 hover:decoration-fd-primary">
          Start again
        </button>
      </p>
    </div>
  );
}

function DemoWindow() {
  const [notes, setNotes] = useState(firstNotes);
  const [place, setPlace] = useState<Place>({ kind: 'all' });
  const [query, setQuery] = useState('');
  const [openId, setOpenId] = useState<number | undefined>(0);
  // A note whose status was just changed stays in the list until another is opened.
  const [keptId, setKeptId] = useState<number>();
  const [newId, setNewId] = useState<number>();
  const [mode, setMode] = useState<Mode>('write');
  // Hides the sidebar in a wide window, and shows it in a narrow one.
  const [isSideToggled, setSideToggled] = useState(false);
  // Only a phone shows one of them at a time.
  const [pane, setPane] = useState<'list' | 'note'>('list');
  const [Editor, setEditor] = useState<typeof EditorType>();
  const searchField = useRef<HTMLInputElement>(null);

  useEffect(() => {
    // Until it arrives, and if it never does, the note is shown without an editor.
    import('./editor').then((module) => setEditor(() => module.Editor)).catch(() => {});
  }, []);

  const terms = parseSearch(query);
  const isTrash = place.kind === 'trash';

  function listed(at: Place, found: Note[], kept?: number, words = terms) {
    const ordered = inOrder(found);
    if (words.length) return search(ordered.filter((note) => note.isTrashed === (at.kind === 'trash')), words);
    return ordered.filter((note) => isIn(note, at) || (note.id === kept && note.isTrashed === (at.kind === 'trash')));
  }
  const list = listed(place, notes, keptId);
  const open = notes.find((note) => note.id === openId);

  function select(id: number | undefined) {
    if (id !== openId) setKeptId(undefined);
    setOpenId(id);
  }

  /** Opens the first note of a new list, unless the open one is in it. */
  function show(at: Place, words: string) {
    const next = listed(at, notes, undefined, parseSearch(words));
    setPlace(at);
    setQuery(words);
    setKeptId(undefined);
    if (!next.some((note) => note.id === openId)) setOpenId(next[0]?.id);
  }

  function go(to: Place) {
    show(to, '');
    if (isSideToggled && isNarrow(searchField.current)) setSideToggled(false);
  }

  function change(id: number, fields: Partial<Note>) {
    const time = new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    setNotes((all) => all.map((note) => (note.id === id ? { ...note, ...fields, time, edited: Math.max(...all.map((other) => other.edited)) + 1 } : note)));
    if (id === openId) setKeptId(id);
  }

  function setTrashed(id: number, isTrashed: boolean) {
    const row = list.findIndex((note) => note.id === id);
    if (id === openId) setOpenId((list[row + 1] ?? list[row - 1])?.id);
    change(id, { isTrashed });
    setKeptId(undefined);
  }

  function drop(id: number, on: Place) {
    if (on.kind === 'trash') return setTrashed(id, true);
    const note = notes.find((note) => note.id === id);
    if (!note) return;
    if (on.kind === 'notebook') change(id, { notebook: on.name, isTrashed: false });
    if (on.kind === 'status') change(id, { status: on.name, isTrashed: false });
    if (on.kind === 'tag') change(id, { tags: cleanTags([...note.tags, on.name].join()), isTrashed: false });
  }

  function newNote() {
    const at: Place = isTrash ? { kind: 'all' } : place;
    const id = Math.max(...notes.map((note) => note.id)) + 1;
    const note: Note = {
      id, title: '', body: '', pinned: false, isTrashed: false,
      notebook: at.kind === 'notebook' ? at.name : '',
      tags: at.kind === 'tag' ? [at.name] : [],
      status: at.kind === 'status' ? at.name : 'none',
      edited: Math.max(...notes.map((other) => other.edited)) + 1,
      time: new Date().toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' }),
    };
    setNotes([...notes, note]);
    setPlace(at);
    setQuery('');
    select(id);
    setNewId(id);
    setPane('note');
    if (mode === 'read') setMode('write');
  }

  function onKeyDown(event: KeyboardEvent) {
    if (!event.metaKey && !event.ctrlKey) return;
    // The website's own search opens with the same keys as "Add Link".
    if (event.key === 'k') event.stopPropagation();
    if (event.code === 'KeyF' && event.shiftKey) searchField.current?.select();
    else if (event.code === 'KeyP' && event.shiftKey) setMode(mode === 'read' ? 'write' : 'read');
    else if (event.code === 'KeyP' && event.altKey) setMode(mode === 'both' ? 'write' : 'both');
    else return;
    event.preventDefault();
  }

  const library = notes.filter((note) => !note.isTrashed);
  const notebooks = [...new Set(notes.map((note) => note.notebook).filter(Boolean))].sort();
  const tags = [...new Set(library.flatMap((note) => note.tags))].sort();
  const item = (to: Place, label: string, icon: ReactNode) => (
    <SideItem
      label={label}
      icon={icon}
      count={to.kind === 'trash' ? 0 : library.filter((note) => isIn(note, to)).length}
      isCurrent={!query && isSame(place, to)}
      onClick={() => go(to)}
      onDrop={to.kind === 'all' ? undefined : (id) => drop(id, to)}
    />
  );
  const name = terms.length ? 'Search' : place.kind === 'all' ? 'All Notes' : place.kind === 'trash' ? 'Trash' : place.kind === 'status' ? statuses[place.name] : place.name;

  return (
    // biome-ignore lint/a11y/noStaticElementInteractions: shortcuts, as in the app
    <div className="demo" onKeyDown={onKeyDown}>
      <section className="demo-window" aria-label="A working copy of BetterNotes" data-side={isSideToggled ? 'toggled' : undefined} data-pane={pane}>
        <nav className="demo-side" aria-label="Notebooks, statuses and tags">
          <div className="demo-lights" aria-hidden="true"><i /><i /><i /></div>
          <div className="demo-side-items">
            {item({ kind: 'all' }, 'All Notes', <NotebookText />)}
            {item({ kind: 'trash' }, 'Trash', <Trash2 />)}
            <h3>Notebooks</h3>
            {notebooks.map((name) => <div key={name}>{item({ kind: 'notebook', name }, name, <Folder />)}</div>)}
            <h3>Status</h3>
            {Object.entries(statuses).map(([name, label]) => (
              <div key={name}>{item({ kind: 'status', name: name as keyof typeof statuses }, label, <StatusIcon status={name as Status} />)}</div>
            ))}
            <h3>Tags</h3>
            {tags.map((name) => <div key={name}>{item({ kind: 'tag', name }, name, <Tag />)}</div>)}
          </div>
        </nav>

        <div className="demo-list">
          <header>
            <IconButton label="Show or hide the sidebar" icon={PanelLeft} onClick={() => setSideToggled(!isSideToggled)} />
            <div className="demo-place">
              <strong>{name}</strong>
              <span aria-live="polite">{list.length === 1 ? '1 note' : `${list.length} notes`}</span>
            </div>
            <span className="demo-new-small"><IconButton label="New note" icon={SquarePen} onClick={newNote} /></span>
          </header>
          <label className="demo-search">
            <Search aria-hidden="true" />
            <input
              ref={searchField}
              type="search"
              value={query}
              placeholder="Search all notes"
              aria-label="Search all notes"
              autoComplete="off"
              spellCheck={false}
              onChange={(event) => show(place, event.target.value)}
              onKeyDown={(event) => event.key === 'Escape' && show(place, '')}
            />
          </label>
          <NoteList
            notes={list}
            openId={openId}
            terms={terms}
            onOpen={(id) => { select(id); setPane('note'); }}
            onMove={select}
            onTrash={(id) => !isTrash && setTrashed(id, true)}
          />
          {!list.length && (
            <Empty
              title={
                terms.length ? 'No notes match'
                : place.kind === 'status' ? `No notes are ${statuses[place.name].toLowerCase()}`
                : place.kind === 'trash' ? 'Trash is empty'
                : place.kind === 'notebook' ? 'This notebook is empty'
                : 'No notes here'
              }
              hint={terms.length ? 'Check the spelling, or try fewer words.' : isTrash ? 'Deleted notes wait here. The app never erases one by itself.' : undefined}
              onNew={terms.length || isTrash ? undefined : newNote}
            />
          )}
        </div>

        <div className="demo-note">
          <header>
            <button type="button" className="demo-back" onClick={() => setPane('list')}><ChevronLeft aria-hidden="true" />Notes</button>
            <fieldset className="demo-modes">
              <legend className="sr-only">View</legend>
              {modes.map(([value, label, icon]) => (
                <IconButton key={value} label={label} icon={icon} aria-pressed={mode === value} onClick={() => setMode(value)} />
              ))}
            </fieldset>
            <IconButton label="New note" icon={SquarePen} onClick={newNote} />
          </header>
          {open ? (
            <OpenNote
              key={open.id}
              note={open}
              mode={mode}
              notebooks={notebooks}
              isNew={open.id === newId}
              Editor={Editor}
              onChange={(fields) => change(open.id, fields)}
              onPutBack={() => setTrashed(open.id, false)}
            />
          ) : (
            <Empty title="No note selected" />
          )}
        </div>
      </section>
    </div>
  );
}

/** Whether the window is too narrow for the sidebar, as decided in demo.css. */
function isNarrow(inside: HTMLElement | null) {
  const window = inside?.closest('.demo-window');
  return !!window && getComputedStyle(window).getPropertyValue('--narrow').trim() === '1';
}

function SideItem({ label, icon, count, isCurrent, onClick, onDrop }: {
  label: string; icon: ReactNode; count: number; isCurrent: boolean; onClick: () => void; onDrop?: (id: number) => void;
}) {
  const [isOver, setOver] = useState(false);
  return (
    <button
      type="button"
      className="demo-item"
      aria-current={isCurrent || undefined}
      data-over={isOver || undefined}
      onClick={onClick}
      onDragOver={(event) => {
        if (!onDrop || !event.dataTransfer.types.includes(NOTE_TYPE)) return;
        event.preventDefault();
        setOver(true);
      }}
      onDragLeave={() => setOver(false)}
      onDrop={(event) => {
        event.preventDefault();
        setOver(false);
        onDrop?.(Number(event.dataTransfer.getData(NOTE_TYPE)));
      }}
    >
      {icon}
      <span>{label}</span>
      {count > 0 && <small>{count}</small>}
    </button>
  );
}

function NoteList({ notes, openId, terms, onOpen, onMove, onTrash }: {
  notes: Note[]; openId?: number; terms: ReturnType<typeof parseSearch>; onOpen: (id: number) => void; onMove: (id: number) => void; onTrash: (id: number) => void;
}) {
  const id = useId();
  const list = useRef<HTMLUListElement>(null);
  const row = notes.findIndex((note) => note.id === openId);

  function onKeyDown(event: KeyboardEvent) {
    const next = { ArrowDown: row + 1, ArrowUp: Math.max(row - 1, 0), Home: 0, End: notes.length - 1 }[event.key];
    if (next !== undefined && notes[next]) {
      onMove(notes[next].id);
      // Not scrollIntoView, which would also move the page.
      const box = list.current!;
      const target = box.children[next] as HTMLElement;
      box.scrollTop = Math.min(Math.max(box.scrollTop, target.offsetTop + target.offsetHeight - box.clientHeight + 8), target.offsetTop - 8);
    } else if (event.key === 'Enter' && notes[row]) onOpen(notes[row].id);
    else if ((event.key === 'Backspace' || event.key === 'Delete') && notes[row]) onTrash(notes[row].id);
    else return;
    event.preventDefault();
  }

  return (
    <ul
      ref={list}
      className="demo-notes"
      role="listbox"
      aria-label="Notes"
      tabIndex={0}
      hidden={!notes.length}
      aria-activedescendant={row >= 0 ? `${id}-${openId}` : undefined}
      onKeyDown={onKeyDown}
    >
      {notes.map((note) => {
        const found = excerpt(note.body, terms);
        const tasks = countTasks(note.body);
        const facts = [tasks.total ? `✓ ${tasks.done}/${tasks.total}` : '', ...note.tags.map((tag) => `#${tag}`)].filter(Boolean);
        return (
          // biome-ignore lint/a11y/useKeyWithClickEvents: the list handles the keys
          <li
            key={note.id}
            id={`${id}-${note.id}`}
            role="option"
            aria-selected={note.id === openId}
            draggable
            onClick={() => onOpen(note.id)}
            onDragStart={(event) => {
              event.dataTransfer.setData(NOTE_TYPE, String(note.id));
              event.dataTransfer.effectAllowed = 'move';
            }}
          >
            <div className="demo-row-title">
              {note.status !== 'none' && <StatusIcon status={note.status} />}
              <strong>{note.title || 'Untitled'}</strong>
              {note.pinned && <Pin className="demo-pinned" role="img" aria-label="Pinned" />}
              <time suppressHydrationWarning>{note.time}</time>
            </div>
            <p className={found || !facts.length ? 'demo-two-lines' : undefined}>
              {found ? <>{found[0]}<mark>{found[1]}</mark>{found[2]}</> : plain(note.body) || 'No text yet'}
            </p>
            {!found && facts.length > 0 && <p className="demo-facts">{facts.join('  ')}</p>}
          </li>
        );
      })}
    </ul>
  );
}

function OpenNote({ note, mode, notebooks, isNew, Editor, onChange, onPutBack }: {
  note: Note; mode: Mode; notebooks: string[]; isNew: boolean; Editor?: ComponentType<ComponentProps<typeof EditorType>>;
  onChange: (fields: Partial<Note>) => void; onPutBack: () => void;
}) {
  const [tags, setTags] = useState<string>();
  const saveTags = () => {
    if (tags !== undefined && cleanTags(tags).join() !== note.tags.join()) onChange({ tags: cleanTags(tags) });
    setTags(undefined);
  };
  return (
    <div className="demo-open">
      {note.isTrashed && (
        <p className="demo-banner">This note is in the trash. <button type="button" onClick={onPutBack}>Put Back</button></p>
      )}
      <div className="demo-heading">
        <input
          // biome-ignore lint/a11y/noAutofocus: only after New Note was chosen
          autoFocus={isNew}
          className="demo-title"
          aria-label="Title"
          placeholder="Untitled"
          value={note.title}
          readOnly={note.isTrashed}
          autoComplete="off"
          onChange={(event) => onChange({ title: event.target.value })}
          onKeyDown={(event) => {
            if (event.key !== 'Enter' || event.nativeEvent.isComposing) return;
            event.preventDefault();
            event.currentTarget.closest('.demo-open')?.querySelector<HTMLElement>('.cm-content')?.focus();
          }}
        />
        <div className="demo-bar">
          <Choice label="Notebook" icon={<Folder />} value={note.notebook} isDisabled={note.isTrashed} options={[['', 'No Notebook'], ...notebooks.map((name): [string, string] => [name, name])]} onChange={(notebook) => onChange({ notebook })} />
          <Choice label="Status" icon={<StatusIcon status={note.status} />} value={note.status} isDisabled={note.isTrashed} options={[['none', 'No Status'], ...Object.entries(statuses)]} onChange={(status) => onChange({ status: status as Status })} />
          <button type="button" className="demo-pin" aria-pressed={note.pinned} aria-label="Pin to the top of the list" title={note.pinned ? 'Unpin' : 'Pin to the top of the list'} disabled={note.isTrashed} onClick={() => onChange({ pinned: !note.pinned })}>
            <Pin aria-hidden="true" />
          </button>
          <input
            className="demo-tags"
            aria-label="Tags, separated by commas"
            placeholder="Add tags"
            value={tags ?? note.tags.join(', ')}
            readOnly={note.isTrashed}
            autoComplete="off"
            autoCapitalize="none"
            spellCheck={false}
            onChange={(event) => setTags(event.target.value)}
            onBlur={saveTags}
            onKeyDown={(event) => event.key === 'Enter' && saveTags()}
          />
        </div>
      </div>
      <div className="demo-body" data-mode={mode}>
        {mode !== 'read' && (
          <div className="demo-text">
            {Editor ? <Editor value={note.body} isReadOnly={note.isTrashed} onChange={(body) => onChange({ body })} /> : <PlainText text={note.body} />}
          </div>
        )}
        {mode !== 'write' && (
          <div className="demo-text">
            <Suspense>
              <Preview text={note.body} onToggle={note.isTrashed ? undefined : (offset) => onChange({ body: toggleTask(note.body, offset) })} />
            </Suspense>
          </div>
        )}
      </div>
    </div>
  );
}

/** The note as the editor will show it, for the page as it's first loaded. */
function PlainText({ text }: { text: string }) {
  return (
    <div className="cm-content">
      {styleLines(text).map((line) => (
        <div key={line.from} className={`cm-line ${line.style}`}>
          {/* biome-ignore lint/suspicious/noArrayIndexKey: fixed text */}
          {line.text ? pieces(line).map((piece, index) => <span key={index} className={piece.style || undefined}>{piece.text}</span>) : <br />}
        </div>
      ))}
    </div>
  );
}

/** A real menu over text as wide as the choice, which a menu alone can't be in every browser. */
function Choice({ label, icon, value, options, isDisabled, onChange }: {
  label: string; icon: ReactNode; value: string; options: [string, string][]; isDisabled: boolean; onChange: (value: string) => void;
}) {
  return (
    <span className="demo-choice">
      {icon}
      <span aria-hidden="true">{options.find(([key]) => key === value)?.[1]}</span>
      <ChevronDown aria-hidden="true" />
      <select aria-label={label} title={label} value={value} disabled={isDisabled} onChange={(event) => onChange(event.target.value)}>
        {options.map(([key, text]) => <option key={key} value={key}>{text}</option>)}
      </select>
    </span>
  );
}

function StatusIcon({ status }: { status: Status }) {
  if (status === 'none') return <CircleDashed aria-hidden="true" />;
  const Mark = { active: null, onHold: null, completed: Check, dropped: X }[status];
  return (
    <span className="demo-status" data-status={status} role="img" aria-label={statuses[status]}>
      {Mark && <Mark aria-hidden="true" />}
    </span>
  );
}

function IconButton({ label, icon: Icon, ...props }: { label: string; icon: LucideIcon } & ComponentProps<'button'>) {
  return <button type="button" className="demo-icon" aria-label={label} title={label} {...props}><Icon aria-hidden="true" /></button>;
}

function Empty({ title, hint, onNew }: { title: string; hint?: string; onNew?: () => void }) {
  return (
    <div className="demo-empty">
      <strong>{title}</strong>
      {hint && <span>{hint}</span>}
      {onNew && <button type="button" onClick={onNew}>New Note</button>}
    </div>
  );
}
