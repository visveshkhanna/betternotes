import assert from 'node:assert/strict';
import { test } from 'node:test';
import { countTasks, nextItem, pieces, plain, styleLines, toggleTask } from './markdown.ts';
import { cleanTags, excerpt, firstNotes, inOrder, isIn, parseSearch, search } from './notes.ts';

const styled = (text: string, style: string) =>
  styleLines(text).flatMap((line) => line.spans.filter((span) => span.style.split(' ').includes(style)).map((span) => line.text.slice(span.from, span.to)));
const titles = (query: string) => search(inOrder(firstNotes), parseSearch(query)).map((note) => note.title);

// The same cases as the app's own tests (MarkdownTests.swift).
test('styles text inside a line', () => {
  assert.deepEqual(styled('a **bold** and *it* and __b__ _i_', 'md-strong'), ['**bold**', '__b__']);
  assert.deepEqual(styled('a **bold** and *it* and __b__ _i_', 'md-em'), ['*it*', '_i_']);
  assert.deepEqual(styled('***both***', 'md-strong'), ['***both***']);
  assert.deepEqual(styled('***both***', 'md-em'), ['***both***']);
  assert.deepEqual(styled('~~gone~~ ~5~', 'md-strike'), ['~~gone~~']);
  assert.deepEqual(styled('snake_case_name 2 * 3 * 4', 'md-em'), []);
  assert.deepEqual(styled('\\*no\\*', 'md-em'), []);
  assert.deepEqual(styled('`a *b*` and ``c ` d``', 'md-code'), ['`a *b*`', '``c ` d``']);
  assert.deepEqual(styled('`a *b*`', 'md-em'), []);
  assert.deepEqual(styled('[text](https://a.b)', 'md-link'), ['[text](https://a.b)']);
  assert.deepEqual(styled('See https://a.b/c_d_e, ok', 'md-link'), ['https://a.b/c_d_e']);
  assert.deepEqual(styled('**a *b* c**', 'md-em'), ['*b*']);
});

test('styles whole lines', () => {
  const styles = (text: string) => styleLines(text).map((line) => line.style);
  assert.deepEqual(styles('## Title\n#tag\n> q\n| a |\n- a\n2. b'), ['md-h2', '', 'md-quote', 'md-table', 'md-item', 'md-item md-number']);
  assert.deepEqual(styles('```\n# not a title\n```\n# title'), ['md-code-line', 'md-code-line', 'md-code-line', 'md-h1']);
  assert.deepEqual(styled('* * *', 'md-marker'), ['* * *']);
  assert.deepEqual(styled('- [x] done', 'md-done'), ['done']);
});

test('pieces add up to the line', () => {
  for (const note of firstNotes) {
    for (const line of styleLines(note.body)) assert.equal(pieces(line).map((piece) => piece.text).join(''), line.text);
  }
});

test('strange lines stay fast', () => {
  const start = performance.now();
  for (const piece of ['[', '*a', '`', '_', '**a ', '[](', '`a']) styleLines(piece.repeat(5000));
  for (const piece of ['[', '*a', '`', '_', '**a ', '[](', '`a']) styleLines(piece.repeat(600).slice(0, 2000));
  assert.ok(performance.now() - start < 2000);
});

test('Return carries a list on, and ends it on an empty item', () => {
  assert.equal(nextItem('- a'), '- ');
  assert.equal(nextItem('  9. a'), '  10. ');
  assert.equal(nextItem('- [x] a'), '- [ ] ');
  assert.equal(nextItem('- [ ] '), null);
  assert.equal(nextItem('text'), undefined);
});

test('ticks and counts tasks', () => {
  const text = 'a\n- [ ] b\n- [x] c';
  assert.equal(toggleTask(text, 4), 'a\n- [x] b\n- [x] c');
  assert.equal(toggleTask(text, text.length), 'a\n- [ ] b\n- [ ] c');
  assert.equal(toggleTask(text, 0), text);
  assert.deepEqual(countTasks(`${text}\n\`\`\`\n- [ ] code\n\`\`\``), { done: 1, total: 2 });
});

test('the list shows text without symbols', () => {
  assert.equal(plain('## Agreed\n\n- [x] Ship **small** [things](http://a.b)\n---\n'), 'Agreed Ship small things');
});

test('searches like the app', () => {
  assert.deepEqual(titles('lentils'), ['Weeknight dal']);
  assert.deepEqual(titles('tag:start-here').length, 2);
  assert.deepEqual(titles('status:active'), ['Website redesign', 'Reading list']);
  assert.deepEqual(titles('status:"on hold"'), ['Kyoto in April']);
  assert.deepEqual(titles('book:work -status:dropped'), ['Website redesign', 'Team meeting']);
  assert.deepEqual(titles('"simmer them"'), ['Weeknight dal']);
  assert.equal(titles('tag:').length, firstNotes.length);
  assert.deepEqual(titles('zzz'), []);
  // Titles first, although the welcome note is pinned.
  assert.equal(titles('reading')[0], 'Reading list');
});

test('marks the match, also after accents and emoji', () => {
  assert.deepEqual(excerpt('Crème 👍 brûlée', parseSearch('brulee')), ['Crème 👍 ', 'brûlée', '']);
  assert.equal(excerpt('nothing', parseSearch('tag:x')), undefined);
});

test('a trashed note is only in the trash', () => {
  const note = { ...firstNotes[2], isTrashed: true };
  assert.ok(isIn(note, { kind: 'trash' }));
  assert.ok(!isIn(note, { kind: 'all' }) && !isIn(note, { kind: 'notebook', name: note.notebook }));
  assert.ok(!isIn(firstNotes[2], { kind: 'trash' }));
});

test('cleans tags', () => assert.deepEqual(cleanTags('#a, b,, a , ##c'), ['a', 'b', 'c']));
