import { importPhone, readSheetAccount, UploadError } from './credit-upload';
import type { Book } from './paper';

export type SheetRow = { id: string; row: number; cells: string[] };
export type SheetGroup = {
  name: string;
  contact: string;
  rows: SheetRow[];
  book?: Book;
  error?: Error;
};

const fold = (s: string) => s.replace(/\s+/g, ' ').toLowerCase();

// The inbox is a snapshot of one linked sheet. A match must be exact, but a
// near match is enough to stop approval when a phone is missing.
export function groupSheetRows(rows: SheetRow[], today: string): SheetGroup[] {
  const groups = new Map<string, SheetGroup>();
  const phones = new Map<string, SheetGroup>();
  const addresses = new Map<string, { groups: Set<SheetGroup>; missingPhone: boolean }>();
  const seenIds = new Map<string, SheetGroup>();
  const seenRows = new Map<number, SheetGroup>();
  function conflict(group: SheetGroup) {
    group.error = new UploadError('conflict', group.rows[0].row);
  }

  for (const item of [...rows].sort((a, b) => a.row - b.row)) {
    const [name, mobile, address] = [0, 1, 2].map((i) =>
      typeof item.cells[i] === 'string' ? item.cells[i].trim() : '',
    );
    const phone = importPhone(mobile);
    const key = JSON.stringify([name, phone ?? mobile, mobile ? '' : address]);
    const group = groups.get(key) ?? { name, contact: phone || mobile || address, rows: [] as SheetRow[] };
    group.rows.push(item);
    groups.set(key, group);

    const priorId = seenIds.get(item.id);
    const priorRow = seenRows.get(item.row);
    if (priorId) conflict(priorId);
    if (priorRow) conflict(priorRow);
    if (priorId || priorRow || !item.id || !Number.isSafeInteger(item.row) || item.row < 2) conflict(group);
    seenIds.set(item.id, group);
    seenRows.set(item.row, group);

    if (phone) {
      const other = phones.get(phone);
      if (other && other !== group) {
        conflict(other);
        conflict(group);
      }
      phones.set(phone, group);
    }
    if (name && address) {
      const pair = JSON.stringify([fold(name), fold(address)]);
      const match = addresses.get(pair) ?? { groups: new Set<SheetGroup>(), missingPhone: false };
      match.groups.add(group);
      if (!phone) match.missingPhone = true;
      addresses.set(pair, match);
    }
  }
  for (const { groups: matches, missingPhone } of addresses.values()) {
    if (missingPhone && matches.size > 1) matches.forEach(conflict);
  }
  for (const group of groups.values()) {
    if (group.error) continue;
    try {
      group.book = readSheetAccount(group.rows, today);
    } catch (error) {
      group.error = error instanceof UploadError ? error : new UploadError('cells', group.rows[0].row);
    }
  }
  return [...groups.values()];
}
