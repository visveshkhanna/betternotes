import { ogImage } from '@/lib/og';
import { tagline } from '@/lib/shared';

// The card for the home page, and the default for pages without their own.
// A route with a .png path, so it is served as image/png.
export const dynamic = 'force-static';

export function GET() {
  return ogImage({
    title: tagline,
    description: 'A small, fast notes app for the Mac. Plain Markdown files, in a folder you own.',
  });
}
