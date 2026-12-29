// Propose promotion's letter (client#51).

/** The letter Propose promotion opens with (client#51): the document's title, the citation and the commit it pins. */
export const proposalWords = (title: string, citation: string, commit: string) =>
  `Would you promote "${title}" at ${commit}? I'd like to cite it as ${citation}; a promotion publishes that one commit, and until it is published the others can't open it.`;

/** The address it goes to: the house conversation where it is offered there, else the first. */
export const proposalAddress = (addresses: string[], inHouse: boolean) => (inHouse ? addresses.find((a) => /house/i.test(a)) : undefined) ?? addresses[0] ?? '';
