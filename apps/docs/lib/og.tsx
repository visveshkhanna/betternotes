import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { ImageResponse } from 'next/og';
import type { ReactNode } from 'react';

// Images rendered at build time from the SVG logo in assets/brand/: the
// Open Graph cards, and the PNG icons that need a raster format (web app
// manifest, Apple touch icon). There is no separate artwork to export.

export const ogSize = { width: 1200, height: 630 };

const root = process.cwd();
const font = (file: string) => readFileSync(join(root, 'node_modules/geist/dist/fonts', file));

export const logoSvg = `data:image/svg+xml;base64,${readFileSync(join(root, 'assets/brand/logo.svg')).toString('base64')}`;

const serif = readFileSync(join(root, 'node_modules/@fontsource/newsreader/files/newsreader-latin-500-normal.woff'));

const fonts = [
  { name: 'Newsreader', data: serif, weight: 500 as const },
  { name: 'Geist', data: font('geist-sans/Geist-Regular.ttf'), weight: 400 as const },
  { name: 'Geist', data: font('geist-sans/Geist-SemiBold.ttf'), weight: 600 as const },
  { name: 'Geist Mono', data: font('geist-mono/GeistMono-Regular.ttf'), weight: 400 as const },
];

function clip(text: string, max: number) {
  return text.length <= max ? text : `${text.slice(0, max - 1).trimEnd()}…`;
}

/** A square PNG of the logo. `opaque` fills the rounded corners, for iOS. */
export function iconImage(size: number, { opaque = false }: { opaque?: boolean } = {}) {
  return new ImageResponse(
    (
      <div
        style={{
          width: '100%',
          height: '100%',
          display: 'flex',
          background: opaque ? '#9c3f14' : 'transparent',
        }}
      >
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img src={logoSvg} width={size} height={size} alt="" />
      </div>
    ),
    { width: size, height: size },
  );
}

export function ogImage({
  title,
  description,
  eyebrow,
  footer,
  titleSize,
}: {
  title: string;
  titleSize?: number;
  description?: string;
  eyebrow?: string;
  footer?: ReactNode;
}) {
  const long = title.length > 28;
  return new ImageResponse(
    (
      <div
        style={{
          width: '100%',
          height: '100%',
          display: 'flex',
          position: 'relative',
          backgroundColor: '#fcfbf7',
          color: '#26241f',
          fontFamily: 'Geist',
        }}
      >
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img
          src={logoSvg}
          width={340}
          height={340}
          alt=""
          style={{ position: 'absolute', right: 88, top: 145 }}
        />
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            justifyContent: 'space-between',
            width: '100%',
            height: '100%',
            padding: '64px 72px',
          }}
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: 16 }}>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={logoSvg} width={44} height={44} alt="" />
            <div style={{ display: 'flex', fontSize: 30, fontWeight: 600, letterSpacing: -0.5 }}>BetterNotes</div>
          </div>

          <div style={{ display: 'flex', flexDirection: 'column', maxWidth: 640, gap: 20 }}>
            {eyebrow ? (
              <div
                style={{
                  display: 'flex',
                  fontFamily: 'Geist Mono',
                  fontSize: 22,
                  color: '#70695e',
                  textTransform: 'uppercase',
                  letterSpacing: 2,
                }}
              >
                {eyebrow}
              </div>
            ) : null}
            <div
              style={{
                display: 'flex',
                fontSize: titleSize ?? (long ? 60 : 72),
                fontFamily: 'Newsreader',
                fontWeight: 500,
                lineHeight: 1.05,
                letterSpacing: -1.5,
              }}
            >
              {title}
            </div>
            {description ? (
              <div style={{ display: 'flex', fontSize: 28, lineHeight: 1.4, color: '#655e52' }}>
                {clip(description, 130)}
              </div>
            ) : null}
          </div>

          <div style={{ display: 'flex', alignItems: 'center', fontFamily: 'Geist Mono', fontSize: 22, color: '#70695e' }}>
            {footer ?? 'betternotes.visvesh.dev'}
          </div>
        </div>
      </div>
    ),
    { ...ogSize, fonts },
  );
}
