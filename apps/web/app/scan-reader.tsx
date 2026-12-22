import { useState, useEffect } from 'react';
import { useApp } from './kit';

export function saveFile(name: string, blob: Blob) {
  const link = document.createElement('a');
  link.href = URL.createObjectURL(blob);
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 10000);
}
const extensions: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'application/pdf': 'pdf',
};
async function hash(file: Blob) {
  const bytes = await crypto.subtle.digest('SHA-256', await file.arrayBuffer());
  return Array.from(new Uint8Array(bytes), (v) => v.toString(16).padStart(2, '0')).join('');
}
export function ScanReader({ localOnly = false }: { localOnly?: boolean }) {
  const { s, owner, t, client } = useApp();
  const [file, pick] = useState<File>(),
    [url, show] = useState(''),
    [copies, list] = useState<string[]>([]);
  const [busy, setBusy] = useState(false),
    [note, set] = useState('');
  const storage =
    !localOnly && owner && client && s.bookOpening ? client.storage.from('station-register') : null;
  useEffect(() => {
    if (!file) {
      show('');
      return;
    }
    const value = URL.createObjectURL(file);
    show(value);
    return () => URL.revokeObjectURL(value);
  }, [file]);
  async function task(fn: () => Promise<void>) {
    if (busy) return;
    setBusy(true);
    set('');
    try {
      await fn();
    } catch {
      set(
        t(
          'Could not verify the private copy. Check storage setup and access.',
          'ప్రైవేట్ ప్రతిని నిర్ధారించలేకపోయాం. నిల్వ అనుమతులను తనిఖీ చేయండి.',
        ),
      );
    } finally {
      setBusy(false);
    }
  }
  async function load() {
    if (!storage) return;
    const names: string[] = [];
    for (let offset = 0; ; offset += 100) {
      const { data, error } = await storage.list(s.stationId, {
        limit: 100,
        offset,
        sortBy: { column: 'name', order: 'asc' },
      });
      if (error) throw error;
      names.push(...data.map((x) => x.name).filter((n) => /^[0-9a-f]{64}\.(jpg|png|pdf)$/.test(n)));
      if (data.length < 100) break;
    }
    list(names);
    set(t(`${names.length} private copies`, `${names.length} ప్రైవేట్ ప్రతులు`));
  }
  async function add() {
    if (
      !file ||
      !storage ||
      !confirm(
        t(
          'Store this page permanently in the owner’s private archive?',
          'ఈ పేజీని యజమాని ప్రైవేట్ రికార్డులో శాశ్వతంగా భద్రపరచాలా?',
        ),
      )
    )
      return;
    const bytes = new Uint8Array(await file.slice(0, 8).arrayBuffer());
    const valid =
      file.type === 'image/jpeg'
        ? bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255
        : file.type === 'image/png'
          ? bytes[0] === 137 && bytes[1] === 80 && bytes[2] === 78 && bytes[3] === 71
          : new TextDecoder().decode(bytes).startsWith('%PDF-');
    if (!valid) throw Error();
    const name = (await hash(file)) + '.' + extensions[file.type];
    const path = s.stationId + '/' + name;
    const { error } = await storage.upload(path, file, {
      upsert: false,
      contentType: file.type,
    });
    if (error && error.statusCode !== '409') throw error;
    const result = await storage.download(path);
    if (!result.data || (await hash(result.data)) !== name.split('.')[0]) throw Error();
    await load();
    set(t('Verified private copy', 'ప్రైవేట్ ప్రతిని నిర్ధారించాం') + ' · ' + name.slice(0, 12));
  }
  return (
    <section className="panel stack">
      <h2>{t('Source pages', 'అసలు పేజీలు')}</h2>
      <small>
        {t(
          'Read one JPEG, PNG or PDF while typing. The page stays on this device and is excluded from drafts. Up to 10 MB.',
          'JPEG, PNG లేదా PDF పేజీ చూసి నమోదు చేయండి. పేజీ ఈ పరికరంలోనే ఉంటుంది. ముసాయిదాలో ఉండదు. గరిష్ఠంగా 10 MB.',
        )}
      </small>
      <label>
        {t('Photo or PDF', 'ఫోటో లేదా PDF')}
        <input
          type="file"
          accept="image/jpeg,image/png,application/pdf"
          disabled={busy}
          onChange={(e) => {
            const v = e.currentTarget.files?.[0];
            e.currentTarget.value = '';
            if (!v) return;
            if (!extensions[v.type] || v.size > 10485760 || v.size === 0) {
              set(t('Choose a JPEG, PNG or PDF up to 10 MB.', '10 MB లోపు JPEG, PNG లేదా PDF ఎంచుకోండి.'));
              return;
            }
            pick(v);
            set('');
          }}
        />
      </label>
      {url && file && (
        <>
          {file.type === 'application/pdf' ? (
            <a href={url} target="_blank" rel="noopener noreferrer">
              {t('Open PDF in new tab', 'PDF కొత్త ట్యాబ్‌లో తెరవండి')}
            </a>
          ) : (
            <a href={url} target="_blank" rel="noopener noreferrer">
              <img
                src={url}
                alt={t('Book page', 'పుస్తకం పేజీ')}
                style={{
                  maxWidth: '100%',
                  maxHeight: '60vh',
                  objectFit: 'contain',
                }}
              />
            </a>
          )}
          <small>{file.name}</small>
          <button onClick={() => pick(undefined)}>{t('Close page', 'పేజీ మూసివేయండి')}</button>
        </>
      )}
      {storage && (
        <>
          {file && (
            <button disabled={busy} onClick={() => task(add)}>
              {t('Archive this page privately', 'ఈ పేజీని ప్రైవేట్‌గా భద్రపరచండి')}
            </button>
          )}
          <button disabled={busy} onClick={() => task(load)}>
            {t('List saved pages', 'భద్రపరచిన పేజీలు')}
          </button>
          {copies.map((name) => (
            <button
              disabled={busy}
              key={name}
              onClick={() =>
                task(async () => {
                  const result = await storage.download(s.stationId + '/' + name);
                  if (!result.data || (await hash(result.data)) !== name.split('.')[0]) throw Error();
                  saveFile(name, result.data);
                })
              }
            >
              {t('Download', 'డౌన్‌లోడ్')} · {name.slice(0, 12)}.{name.split('.')[1]}
            </button>
          ))}
        </>
      )}
      {note && <small role="status">{note}</small>}
    </section>
  );
}
