export function matches(page, fixture) {
  return (
    page?.task?.number === fixture.number &&
    page.task.title === fixture.title &&
    Array.isArray(page.layers) &&
    page.layers.some(
      (layer) =>
        Array.isArray(layer) &&
        layer.some(
          (act) =>
            act?.name === fixture.activity &&
            act.binding?.state === 'live' &&
            act.binding.words === fixture.words,
        ),
    )
  );
}
