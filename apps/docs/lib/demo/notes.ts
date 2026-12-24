import samples from '../../samples.json' with { type: 'json' };
import { plain } from './markdown.ts';

export const statuses = {
  active: 'Active',
  onHold: 'On Hold',
  completed: 'Completed',
  dropped: 'Dropped',
} as const;
export type Status = keyof typeof statuses | 'none';

export interface Note {
  id: number;
  title: string;
  /** Empty for a note outside every notebook. */
  notebook: string;
  tags: string[];
  status: Status;
  pinned: boolean;
  body: string;
  /** Higher is more recent. */
  edited: number;
  time: string;
  isTrashed: boolean;
}

export type Place = { kind: 'all' } | { kind: 'trash' } | { kind: 'notebook' | 'tag'; name: string } | { kind: 'status'; name: keyof typeof statuses };

// The app's own welcome note is about keys and menus that a web page doesn't have.
const WELCOME = `This is a working copy of BetterNotes, right here on the page. Change anything you like: it isn't saved or sent anywhere.

## Things to try

- [x] Open BetterNotes
- [ ] Click the box on this line to tick it
- [ ] Click **No Status** under the title and choose **Active**
- [ ] Search for a word, or for \`status:active\`
- [ ] Click the eye at the top to see the finished page
- [ ] Choose a tag in the sidebar, or drag a note onto one

## On your Mac

Every note is a plain Markdown file and every notebook is a folder, so other apps can open them too.
`;

export const firstNotes: Note[] = samples.map((sample, index) => {
  // The samples sit in one notebook in the app, so that they're easy to trash together.
  const parts = sample.path.replace(/^Samples\//, '').replace(/\.md$/, '').split('/');
  const title = parts.pop()!;
  return {
    id: index,
    title,
    notebook: parts.join('/'),
    tags: sample.tags,
    status: sample.status as Status,
    pinned: sample.pinned,
    body: title === 'Welcome to BetterNotes' ? WELCOME : sample.body,
    edited: -index,
    time: '9:41 AM',
    isTrashed: false,
  };
});

export function isIn(note: Note, place: Place): boolean {
  if (note.isTrashed || place.kind === 'trash') return note.isTrashed && place.kind === 'trash';
  switch (place.kind) {
    case 'all': return true;
    case 'notebook': return note.notebook === place.name;
    case 'status': return note.status === place.name;
    case 'tag': return note.tags.includes(place.name);
  }
}

export function inOrder(notes: Note[]): Note[] {
  return [...notes].sort((a, b) => Number(b.pinned) - Number(a.pinned) || b.edited - a.edited);
}

/** Lower case without accents. Each character stays one character, so positions still match the original. */
const fold = (text: string) => Array.from(text, (character) => character.normalize('NFD')[0].toLowerCase()[0].padEnd(character.length)).join('');
const has = (text: string, part: string) => fold(text).includes(part);

interface Term {
  field: string;
  text: string;
  isExcluded: boolean;
}

/** `lentils tag:quick -status:dropped "exact words"`, as in the app. */
export function parseSearch(input: string): Term[] {
  return [...input.matchAll(/(-?)(?:(book|tag|status|title|body):)?(?:"([^"]*)"?|(\S+))/gi)]
    .map(([, minus, field, quoted, word]) => ({ field: field?.toLowerCase() ?? 'any', text: fold(quoted ?? word ?? ''), isExcluded: minus === '-' }))
    // `tag:` with nothing after it is still being typed.
    .filter((term) => term.text && !(term.field === 'any' && /^(book|tag|status|title|body):$/.test(term.text)));
}

function matches(note: Note, { field, text }: Term, all: Note[]): boolean {
  switch (field) {
    case 'title': return has(note.title, text);
    case 'body': return has(note.body, text);
    case 'book': return has(note.notebook, text);
    case 'status': return fold(note.status).startsWith(text.replace(/[^a-z]/g, ''));
    case 'tag': {
      // Once a whole tag is typed, `tag:app` shouldn't also find "apple".
      const isWhole = all.some((other) => other.tags.some((tag) => fold(tag) === text));
      return note.tags.some((tag) => (isWhole ? fold(tag) === text : fold(tag).startsWith(text)));
    }
    default: return has(note.title, text) || has(note.body, text) || note.tags.some((tag) => has(tag, text));
  }
}

/** Notes whose title matches come first. Otherwise the order is kept. */
export function search(notes: Note[], terms: Term[]): Note[] {
  const found = notes.filter((note) => terms.every((term) => matches(note, term, notes) !== term.isExcluded));
  const words = terms.filter((term) => term.field === 'any' && !term.isExcluded);
  const inTitle = (note: Note) => words.some((term) => has(note.title, term.text));
  return [...found.filter(inTitle), ...found.filter((note) => !inTitle(note))];
}

/** The text around the first match, split so the match can be marked. */
export function excerpt(body: string, terms: Term[]): [before: string, match: string, after: string] | undefined {
  const text = plain(body);
  const folded = fold(text);
  const first = terms
    .filter((term) => !term.isExcluded && (term.field === 'any' || term.field === 'body'))
    .map((term) => ({ at: folded.indexOf(term.text), length: term.text.length }))
    .filter(({ at }) => at >= 0)
    .sort((a, b) => a.at - b.at)[0];
  if (!first) return undefined;
  const start = Math.max(0, first.at - 30);
  const end = first.at + first.length;
  return [(start ? '…' : '') + text.slice(start, first.at), text.slice(first.at, end), text.slice(end, end + 160)];
}

export const cleanTags = (text: string) => [...new Set(text.split(',').map((tag) => tag.trim().replace(/^#+/, '')).filter(Boolean))];
