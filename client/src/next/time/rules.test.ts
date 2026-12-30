import { describe, expect, it } from 'vitest';
import { allZones, canAddSlot, isHours, isTime, isWindow, missedWords, moveSlot, slotWords, workInQuietWords } from './rules';

describe('rhythm rules', () => {
  it("says a slot's words by its record, else by its due instant", () => {
    const now = '2026-11-10T12:00:00Z';
    expect(slotWords(null, '2026-11-10T12:00:01Z', now)).toBe('NOT YET TODAY');
    expect(slotWords(null, '2026-11-10T12:00:00Z', now)).toBe('DUE, NOTHING RECORDED YET');
    expect(slotWords(null, '2026-11-10T08:00:00Z', now)).toBe('DUE, NOTHING RECORDED YET');
    expect(slotWords('ran', '2026-11-10T08:00:00Z', now)).toBe('RAN TODAY');
    expect(slotWords('missed', '2026-11-10T08:00:00Z', now)).toBe('TODAY: MISSED');
    expect(slotWords('rested: care', '2026-11-10T13:00:00Z', now)).toBe('TODAY: RESTED: CARE');
  });

  it('says a missed slot as day, time, one-off and reason', () => {
    expect(missedWords({ day: '2026-11-09', slot: '22:30', outcome: 'missed' })).toBe('2026-11-09 22:30');
    expect(missedWords({ day: '2026-11-09', slot: 'once 07:15', outcome: 'missed: it began, and no end was recorded' })).toBe(
      '2026-11-09 07:15 · one-off · it began, and no end was recorded',
    );
  });

  it('reads times and windows', () => {
    expect(isTime('09:30')).toBe(true);
    expect(isTime('24:00')).toBe(false);
    expect(isTime('9:30')).toBe(false);
    expect(isWindow('08:00-22:00')).toBe(true);
    expect(isWindow('08:00')).toBe(false);
    expect(isWindow('08:00-22:00-23:00')).toBe(false);
    expect(isHours('4')).toBe(true);
    expect(isHours('0')).toBe(true);
    expect(isHours('four')).toBe(false);
  });

  it('moves a slot without ever dropping one', () => {
    expect(moveSlot(['10:00', '15:00'], '15:00', '16:30')).toEqual(['10:00', '16:30']);
    expect(moveSlot(['10:00'], '11:00', '12:00')).toEqual(['10:00']);
  });

  it('adds under the bound of four, never a duplicate', () => {
    expect(canAddSlot(['10:00'], '12:00')).toBe(true);
    expect(canAddSlot(['10:00'], '10:00')).toBe(false);
    expect(canAddSlot(['01:00', '02:00', '03:00', '04:00'], '05:00')).toBe(false);
    expect(canAddSlot([], '')).toBe(false);
  });

  it('offers the current zone and the device zone first among the known', () => {
    expect(allZones('Etc/UTC', 'America/Los_Angeles', ['Europe/Paris'])).toEqual(['America/Los_Angeles', 'Etc/UTC', 'Europe/Paris']);
    expect(allZones('Etc/UTC', null, ['Etc/UTC'])).toEqual(['Etc/UTC']);
  });
  it('says work in quiet hours in one set of words, and that it has no effect with no quiet hours (sunna#173)', () => {
    expect(workInQuietWords('Lily', 'on', true)).toBe("Work in quiet hours: on. Lily's work line runs through her quiet hours.");
    expect(workInQuietWords('Lily', 'held', false)).toBe(
      "Work in quiet hours: held. Lily's work line is held inside her quiet hours: it starts nothing, and a run's next step waits for their end. With no quiet hours set, it has no effect.",
    );
  });
});
