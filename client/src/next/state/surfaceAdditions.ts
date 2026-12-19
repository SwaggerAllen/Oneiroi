/** A comma separates family or whole-selection names on a scheduled item. */
export function surfaceAdditionNames(value: string): string[] {
  return [...new Set(value.split(',').map((part) => part.trim()).filter(Boolean))];
}

/** A scheduled item's additions and their recorded author. */
export function surfaceAdditionLabel(names: string[] | undefined, author: string | null): string | null {
  if (!names?.length) return null;
  return `Expands ${names.join(', ')}${author ? ` (added by ${author})` : ''}`;
}
