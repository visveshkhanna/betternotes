import Link from 'next/link';
import type { ReactNode } from 'react';
import { DownloadButton } from '@/components/download';
import { Keys } from '@/components/keys';
import { Window } from '@/components/window';
import { description, githubUrl, tagline } from '@/lib/shared';

export default function HomePage() {
  return (
    <main className="mx-auto w-full max-w-6xl flex-1 px-6">
      <section className="pt-16 pb-12 sm:pt-24">
        <h1 className="max-w-3xl text-5xl leading-[1.05] tracking-tight text-balance sm:text-7xl">{tagline}</h1>
        <p className="mt-6 max-w-xl text-lg text-pretty text-fd-muted-foreground">{description}</p>
        <div className="mt-8 flex flex-wrap items-center gap-x-6 gap-y-4">
          <DownloadButton />
          <Link href="/docs/quick-start" className="font-medium underline decoration-fd-border underline-offset-4 hover:decoration-fd-primary">
            Take the tour
          </Link>
        </div>
        <p className="mt-4 text-sm text-fd-muted-foreground">Free and open source. macOS 15 or later, Apple silicon and Intel.</p>
      </section>

      <Window
        name="hero"
        eager
        alt="BetterNotes with its sidebar of notebooks, statuses and tags, a list of notes, and a project note open in the editor"
      />

      <OnDisk />

      <Feature
        title="Get anywhere by name"
        image={<Window name="quickopen" alt="Quick Open listing a notebook, notes, a tag and commands that match “re”" />}
      >
        <p>
          <Keys keys="⌘P" /> finds any note, notebook, tag, heading or command. When it’s the words inside a note you
          remember, <Keys keys="⇧⌘F" /> searches everything as you type, and <code>tag:</code>, <code>status:</code> or{' '}
          <code>book:</code> narrows it down.
        </p>
        <More href="/docs/guides/finding-notes">Finding notes</More>
      </Feature>

      <Feature
        flip
        title="Know where things stand"
        image={<Window name="status" alt="The Active status chosen in the sidebar, listing the two active notes" />}
      >
        <p>
          Give a note a status: Active, On Hold, Completed or Dropped. Each has its own list, one click away. Pin what
          matters this week, and tick tasks right in the text.
        </p>
        <More href="/docs/guides/organising">Organising notes</More>
      </Feature>

      <Feature
        title="Write Markdown, see the page"
        image={<Window name="preview" alt="A note in Markdown on the left and its preview on the right" />}
      >
        <p>
          Formatting shows as you type, and lists carry on by themselves. <Keys keys="⌥⌘P" /> puts the finished page
          beside your text, with tables, code and tasks.
        </p>
        <More href="/docs/guides/writing">Writing</More>
      </Feature>

      <Light />

      <section className="border-t py-20">
        <h2 className="font-serif text-4xl tracking-tight">Start with a folder of samples</h2>
        <p className="mt-4 max-w-xl text-fd-muted-foreground">
          The first launch sets up a few example notes and a short list of things to try. Trash them in one go when
          you’re done.
        </p>
        <div className="mt-8 flex flex-wrap items-center gap-x-6 gap-y-4">
          <DownloadButton />
          <a href={githubUrl} className="font-medium underline decoration-fd-border underline-offset-4 hover:decoration-fd-primary">
            Source on GitHub
          </a>
        </div>
      </section>
    </main>
  );
}

const NOTE: [string, string][] = [
  ['text-fd-muted-foreground', '---'],
  ['text-fd-muted-foreground', 'tags: [design, web]'],
  ['text-fd-muted-foreground', 'status: active'],
  ['text-fd-muted-foreground', '---'],
  ['', ''],
  ['', 'Goal: a home page that loads in under a second.'],
  ['', ''],
  ['font-semibold', '## This week'],
  ['', ''],
  ['', '- [x] Sketch three layouts'],
  ['', '- [ ] Pick one and build a rough version'],
];

function OnDisk() {
  return (
    <section className="grid items-center gap-10 py-24 lg:grid-cols-2 lg:gap-16">
      <div>
        <h2 className="font-serif text-4xl tracking-tight text-balance">Your notes are just files</h2>
        <div className="mt-4 max-w-lg space-y-4 text-fd-muted-foreground">
          <p>
            A note is a <code>.md</code> file and a notebook is a folder. There’s no database to export from and no
            account to lose. Tags and status are a few readable lines at the top.
          </p>
          <p>
            Edit the same files with another app, a script or an AI agent if you like. BetterNotes notices the change,
            and asks before anything you wrote would be replaced.
          </p>
        </div>
        <More href="/docs/reference/files">How notes are stored</More>
      </div>
      <figure className="min-w-0 overflow-hidden rounded-xl border bg-fd-card">
        <figcaption className="border-b px-5 py-3 font-mono text-xs text-fd-muted-foreground">
          BetterNotes/Work/Website redesign.md
        </figcaption>
        <pre className="overflow-x-auto p-5 text-sm leading-relaxed">
          {NOTE.map(([look, line], number) => (
            // biome-ignore lint/suspicious/noArrayIndexKey: fixed lines
            <span key={number} className={`block min-h-[1.6em] ${look}`}>
              {line}
            </span>
          ))}
        </pre>
      </figure>
    </section>
  );
}

function Feature({ title, children, image, flip = false }: { title: string; children: ReactNode; image: ReactNode; flip?: boolean }) {
  return (
    <section className={`grid items-center gap-10 py-16 lg:gap-16 ${flip ? 'lg:grid-cols-[3fr_2fr]' : 'lg:grid-cols-[2fr_3fr]'}`}>
      <div className={flip ? 'lg:order-2' : ''}>
        <h2 className="font-serif text-4xl tracking-tight text-balance">{title}</h2>
        <div className="mt-4 text-fd-muted-foreground">{children}</div>
      </div>
      <div className="min-w-0">{image}</div>
    </section>
  );
}

function More({ href, children }: { href: string; children: ReactNode }) {
  return (
    <Link href={href} className="mt-5 inline-block font-medium text-fd-primary underline-offset-4 hover:underline">
      {children}
    </Link>
  );
}

function Light() {
  const facts: [string, string][] = [
    ['1.6 MB', 'to download. No web browser hides inside, and it makes no network requests.'],
    ['¼ second', 'from launch to your list of notes, after the first time.'],
    ['50 ms', 'for Quick Open to appear, searching every title.'],
  ];
  return (
    <section className="border-t py-20">
      <h2 className="font-serif text-4xl tracking-tight">Small on purpose</h2>
      <dl className="mt-10 grid gap-10 sm:grid-cols-3">
        {facts.map(([figure, meaning]) => (
          <div key={figure}>
            <dt className="font-serif text-4xl text-fd-primary">{figure}</dt>
            <dd className="mt-2 max-w-xs text-fd-muted-foreground">{meaning}</dd>
          </div>
        ))}
      </dl>
      <p className="mt-10 text-sm text-fd-muted-foreground">Times are for a library of 10,000 notes on an M4 Pro.</p>
    </section>
  );
}
