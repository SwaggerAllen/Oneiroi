type Row = {
  email: string;
  password: string;
  number: number;
  title: string;
  activity: string;
  words: string;
};
export const fixtures: Record<'small' | 'aged', Row> = JSON.parse(process.env.FIXTURES!);
