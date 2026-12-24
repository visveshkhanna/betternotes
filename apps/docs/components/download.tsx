'use client';
import { Download as DownloadIcon } from 'lucide-react';
import { useEffect, useState } from 'react';
import { gitConfig, releasesUrl } from '@/lib/shared';

type Release = { tag_name: string; assets: { name: string; browser_download_url: string; size: number }[] };

/**
 * The latest disk image, read from GitHub in the visitor's browser so the site
 * never goes stale. Without it, links to the releases page.
 */
export function DownloadButton() {
  const [release, setRelease] = useState<Release | null>(null);
  useEffect(() => {
    fetch(`https://api.github.com/repos/${gitConfig.user}/${gitConfig.repo}/releases/latest`)
      .then((response) => (response.ok ? response.json() : null))
      .then(setRelease)
      .catch(() => {});
  }, []);
  const image = release?.assets.find((asset) => asset.name.endsWith('.dmg'));
  return (
    <a
      href={image?.browser_download_url ?? releasesUrl}
      className="not-prose inline-flex items-center gap-2 rounded-lg bg-fd-primary px-5 py-2.5 font-medium text-fd-primary-foreground no-underline transition hover:brightness-110"
    >
      <DownloadIcon className="size-4" /> Download for Mac
      {release && image && (
        <span className="font-normal opacity-80">
          {release.tag_name.replace(/^v/, '')} · {(image.size / 1_000_000).toFixed(1)} MB
        </span>
      )}
    </a>
  );
}
