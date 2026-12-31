import { describe, expect, it } from 'vitest';
import table from './grammar.json';
import { namedAmong, parseTasks, type Handled } from './grammar';

// seshat/turns#4's one table, the server's readers' too
// (test/oneiroi/seshat/mention_grammar_test.exs): a row the client's
// reader answers otherwise fails here, as it fails there.

const members = table.members as (Handled & { name: string })[];
const residents = members.filter((m) => m.kind === 'resident');

describe('the shared mention grammar (seshat/turns#4)', () => {
  for (const row of table.rows) {
    it('the house reader on ' + JSON.stringify(row.text), () => {
      expect(
        namedAmong(members, row.text)
          .map((m) => m.id)
          .sort(),
      ).toEqual([...row.named].sort());
    });
    it('the task reader on ' + JSON.stringify(row.text), () => {
      expect(parseTasks(row.text, residents)).toEqual({ bare: row.bare, sessions: row.sessions, coders: row.coders, plain: row.plain });
    });
  }
});
