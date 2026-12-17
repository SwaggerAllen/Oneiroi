export function performanceVerdict(stats, profile) {
  if (
    !Number.isFinite(stats.max) ||
    !Number.isFinite(stats.median) ||
    stats.dropped !== 0 ||
    stats.count !== (profile === 'history' ? 300 : 10)
  )
    return 'INVALID';
  if (profile === 'history' && !Number.isFinite(stats.p95)) return 'INVALID';
  if (stats.max >= 5000 || stats.p95 > 750) return 'FAIL';
  return 'PASS';
}

export function journeyVerdict(results) {
  if (results.some((r) => r.status !== 'passed')) return 'FAIL';
  if (
    results
      .map((r) => r.id)
      .sort()
      .join() !== 'J01,J02,J02,J06,J07,J08,J09'
  )
    return 'INVALID';
  for (const size of ['small', 'aged']) {
    const timing = results.find((r) => r.id === 'J02' && Number.isFinite(r.timing[size + '_ms']));
    if (!timing) return 'INVALID';
    if (timing.timing[size + '_ms'] > 5000) return 'FAIL';
  }
  return 'PASS';
}
