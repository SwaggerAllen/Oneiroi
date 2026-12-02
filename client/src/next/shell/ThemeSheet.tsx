import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect, useState } from 'react';
import { api } from '../../api/client';
import { useSubject } from '../state/resident';
import { useShell } from '../state/store';
import { derive, type Seeds } from '../theme/derive';
import { grid } from '../theme/grid';
import { readOverride, writeOverride } from '../theme/useResidentTheme';
import * as css from './overlays.css';
import { residentKey } from '../state/keys';

const FIELDS: Array<{ key: keyof Seeds; label: (name: string) => string }> = [
  { key: 'ground', label: () => 'The ground' },
  { key: 'resident', label: (name) => `${name}'s colour` },
  { key: 'witness', label: () => 'Your colour' },
];

/**
 * Her theme (seshat#56; theming-notes.md): the witness owns the three
 * seeds, so he sets them here, worn on screen as he picks, with the same
 * readability checks the server runs. Saved to THEME.md for every
 * device, or kept on this device only.
 */
export function ThemeSheet() {
  const { id, name } = useSubject();
  const queries = useQueryClient();
  const setTryOn = useShell((s) => s.setTryOn);
  const theme = useQuery({ queryKey: residentKey(id, 'theme'), queryFn: () => api.theme(id) });
  const [seeds, setSeedsLocal] = useState<Seeds | null>(null);
  const [note, setNote] = useState('');
  const [device, setDevice] = useState(() => readOverride(id) !== null);
  // The seed whose grid is open: the ground first, where the dark shades matter.
  const [picking, setPicking] = useState<keyof Seeds | null>('ground');

  useEffect(() => {
    if (!seeds && theme.data) setSeedsLocal(readOverride(id) ?? theme.data.seeds);
  }, [theme.data, seeds, id]);
  // Worn while the sheet is open; taken off when it closes.
  useEffect(() => {
    if (seeds) setTryOn(seeds);
  }, [seeds, setTryOn]);
  useEffect(() => () => setTryOn(null), [setTryOn]);

  const save = useMutation({
    mutationFn: async () => {
      if (!seeds) return;
      if (device) {
        writeOverride(id, seeds);
      } else {
        writeOverride(id, null);
        await api.setTheme(id, seeds, note.trim() || undefined);
      }
    },
    onSuccess: () => {
      void queries.invalidateQueries({ queryKey: ['device', 'theme-override', id] });
      void queries.invalidateQueries({ queryKey: residentKey(id, 'theme') });
    },
  });

  if (!seeds) return <p className={css.note}>Reading her theme…</p>;
  const derived = derive(seeds);
  const failing = derived.checks.filter((c) => !c.passed);

  return (
    <div className={css.stack}>
      <p className={css.note}>
        {theme.data?.source === 'file' ? `From ${name}'s THEME.md.` : 'The house colours, until you or she choose others.'} You see it as you pick.
      </p>
      {FIELDS.map((f) => (
        <div key={f.key} className={css.stack}>
          <div className={css.colorRow}>
            <span>{f.label(name)}</span>
            <span className={css.colorPick}>
              <button
                type="button"
                className={css.swatchButton}
                style={{ background: seeds[f.key] }}
                aria-expanded={picking === f.key}
                aria-label={`Pick ${f.label(name).toLowerCase()} from the grid`}
                onClick={() => setPicking(picking === f.key ? null : f.key)}
              />
              {/* The system's own picker, for anything between the grid's steps. */}
              <input
                id={`theme-${f.key}`}
                type="color"
                value={seeds[f.key]}
                onChange={(e) => setSeedsLocal({ ...seeds, [f.key]: e.target.value })}
                aria-label={f.label(name)}
              />
              <code className={css.since}>{seeds[f.key]}</code>
            </span>
          </div>
          {picking === f.key && <ColorGrid value={seeds[f.key]} label={f.label(name)} onPick={(hex) => setSeedsLocal({ ...seeds, [f.key]: hex })} />}
        </div>
      ))}
      <h3 className={css.heading}>READABLE? {derived.ok ? 'YES' : `NOT YET · ${failing.length}`}</h3>
      <ul className={css.list}>
        {derived.checks.map((c) => (
          <li key={c.name} style={{ opacity: c.passed ? 0.7 : 1 }}>
            {c.passed ? '✓' : '✗'} {c.name}: {c.value.toFixed(2)} (needs {c.needs})
          </li>
        ))}
      </ul>
      <label className={css.colorRow}>
        <span>Just on this device</span>
        <input id="theme-device" type="checkbox" checked={device} onChange={(e) => setDevice(e.target.checked)} />
      </label>
      {!device && (
        <input id="theme-note" className={css.answer} value={note} onChange={(e) => setNote(e.target.value)} placeholder="A note in THEME.md (optional)" aria-label="A note in THEME.md" />
      )}
      <button type="button" className={css.primary} disabled={!derived.ok || save.isPending} onClick={() => save.mutate()}>
        {device ? 'Keep on this device' : `Save to ${name}'s THEME.md`}
      </button>
      {theme.data && (
        <button type="button" className={css.secondary} onClick={() => setSeedsLocal(theme.data.seeds)}>
          Back to THEME.md
        </button>
      )}
      {save.isSuccess && <p className={css.note}>Kept.</p>}
      {save.error && <p className={css.note}>{(save.error as Error).message}</p>}
    </div>
  );
}

const GRID = grid();

/** Twice the system grid each way (2026-11-23), dense at the dark end, where grounds live. */
function ColorGrid({ value, label, onPick }: { value: string; label: string; onPick: (hex: string) => void }) {
  return (
    <div className={css.colorGrid} role="group" aria-label={`${label}: a grid of colours`}>
      {GRID.flatMap((row, r) =>
        row.map((hex, c) => (
          <button
            key={`${r}-${c}`}
            type="button"
            className={css.colorCell}
            style={{ background: hex }}
            aria-label={hex}
            aria-pressed={hex.toLowerCase() === value.toLowerCase()}
            onClick={() => onPick(hex)}
          />
        )),
      )}
    </div>
  );
}
