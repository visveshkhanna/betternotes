import { createGetUrl } from 'fumadocs-core/source';

export const appName = 'BetterNotes';
export const siteUrl = 'https://betternotes.visvesh.dev';
export const tagline = 'Notes that stay out of your way.';
export const description =
  'BetterNotes is a small, fast notes app for the Mac. Every note is a plain Markdown file in a folder you own, and everything is a keystroke away.';
export const docsRoute = '/docs';
export const docsImageRoute = '/og/docs';
export const docsContentRoute = '/llms.mdx/docs';

export const gitConfig = {
  user: 'visveshkhanna',
  repo: 'betternotes',
  branch: 'main',
  // where the pages live in the repository
  contentDir: 'apps/docs/content/docs',
};

export const githubUrl = `https://github.com/${gitConfig.user}/${gitConfig.repo}`;
export const releasesUrl = `${githubUrl}/releases`;

const getContentUrl = createGetUrl(docsContentRoute);

export function getPageMarkdownUrl(page: { slugs: string[]; locale?: string }) {
  const segments = [...page.slugs, 'content.md'];

  return { segments, url: getContentUrl(segments, page.locale) };
}

const getImageUrl = createGetUrl(docsImageRoute);

export function getPageImageUrl(page: { slugs: string[]; locale?: string }) {
  const segments = [...page.slugs, 'image.png'];

  return { segments, url: getImageUrl(segments, page.locale) };
}
