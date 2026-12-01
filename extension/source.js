// Derived from vanloctech/youwee (MIT), see LICENSE.
  const ALLOWLIST_HOSTS = [
    'youtube.com',
    'youtu.be',
    'music.youtube.com',
    'tiktok.com',
    'instagram.com',
    'facebook.com',
    'fb.watch',
    'x.com',
    'twitter.com',
    'vimeo.com',
    'twitch.tv',
    'clips.twitch.tv',
    'bilibili.com',
    'b23.tv',
    'dailymotion.com',
    'dai.ly',
    'soundcloud.com',
  ];

  const YOUTUBE_HOSTS = new Set([
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'music.youtube.com',
    'youtu.be',
  ]);

  function normalizeHost(hostname) {
    return String(hostname || '')
      .toLowerCase()
      .replace(/^www\./, '');
  }

  function hostMatches(hostname, allowlistHost) {
    const normalizedHost = normalizeHost(hostname);
    const normalizedAllowlistHost = normalizeHost(allowlistHost);
    return (
      normalizedHost === normalizedAllowlistHost ||
      normalizedHost.endsWith(`.${normalizedAllowlistHost}`)
    );
  }

  function parseHttpUrl(rawUrl) {
    try {
      const parsed = new URL(rawUrl);
      if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
        return null;
      }
      return parsed;
    } catch {
      return null;
    }
  }

  function isYouTubeUrl(rawUrl) {
    const parsed = parseHttpUrl(rawUrl);
    if (!parsed) return false;
    return YOUTUBE_HOSTS.has(parsed.hostname.toLowerCase());
  }

  function isAllowlistedUrl(rawUrl) {
    const parsed = parseHttpUrl(rawUrl);
    if (!parsed) return false;
    const host = parsed.hostname.toLowerCase();
    return ALLOWLIST_HOSTS.some((allowlistHost) => hostMatches(host, allowlistHost));
  }

  function normalizeVideoUrl(rawUrl) {
    const parsed = parseHttpUrl(rawUrl);
    if (!parsed) return rawUrl;

    const host = parsed.hostname.toLowerCase();
    if (YOUTUBE_HOSTS.has(host)) {
      const hasVideoId = parsed.searchParams.has('v') || host === 'youtu.be';
      if (hasVideoId) {
        parsed.searchParams.delete('list');
        parsed.searchParams.delete('index');
      }
    }

    return parsed.toString();
  }


