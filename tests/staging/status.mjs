// The release gate's commit status (apsu#78): one context on the pinned
// staging commit, success only when every part of a gate run passed on
// that same commit. A push moves the release PR's head, and the status
// stays on the commit it measured.
const repo = 'SwaggerAllen/Oneiroi';
export const context = 'staging-performance';

const sha40 = /^[a-f0-9]{40}$/;

// Each part's {verdict, sha}; the worst verdict wins, and a part that
// measured another commit, or none, cannot count.
export function gateVerdict(parts, sha) {
  if (!sha40.test(sha ?? '') || parts.length === 0) return 'BLOCKED';
  const verdicts = parts.map((p) => (p?.sha === sha ? p.verdict : 'BLOCKED'));
  for (const v of ['FAIL', 'BLOCKED', 'INVALID'])
    if (verdicts.includes(v)) return v;
  return verdicts.every((v) => v === 'PASS') ? 'PASS' : 'BLOCKED';
}

export function statusFor(verdict) {
  if (verdict === 'PASS') return 'success';
  if (verdict === 'FAIL') return 'failure';
  return 'error';
}

export function describe(parts, verdict) {
  const named = parts.map((p) => p.name + ' ' + (p.verdict || 'none')).join(', ');
  return (verdict + ': ' + named).slice(0, 140);
}

// `post(path, body)` sends to the repository's API and resolves its status code.
export async function postStatus(post, { sha, verdict, url, description }) {
  if (!sha40.test(sha ?? '')) throw new Error('no pinned commit to mark');
  if (!/^https:\/\/github\.com\/SwaggerAllen\/Oneiroi\/actions\/runs\/[0-9]+$/.test(url ?? ''))
    throw new Error('the status links to this run only');
  const code = await post('/statuses/' + sha, {
    state: statusFor(verdict),
    context,
    target_url: url,
    description,
  });
  if (code !== 201) throw new Error('status not recorded');
  return statusFor(verdict);
}

export function githubPost(token) {
  return async (path, body) => {
    const res = await fetch('https://api.github.com/repos/' + repo + path, {
      method: 'POST',
      headers: {
        Authorization: 'Bearer ' + token,
        Accept: 'application/vnd.github+json',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(body),
      redirect: 'error',
      signal: AbortSignal.timeout(8000),
    });
    return res.status;
  };
}

if (import.meta.url === 'file://' + process.argv[1]) {
  const env = process.env;
  const sha = env.EXPECTED_SHA;
  const parts = [
    { name: 'preview', verdict: env.PREVIEW_VERDICT, sha: env.PREVIEW_SHA },
    { name: 'upgrade', verdict: env.UPGRADE_VERDICT, sha: env.UPGRADE_SHA },
  ];
  const verdict = gateVerdict(parts, sha);
  const state = await postStatus(githubPost(env.GH_TOKEN), {
    sha,
    verdict,
    url: env.RUN_URL,
    description: describe(parts, verdict),
  });
  console.log(context + ' ' + state + ' on ' + sha + ' (' + verdict + ')');
}
