import { useState, useEffect, useRef } from 'react';
import { Paperclip, X } from 'lucide-react';
import { useApp } from './kit';
const training = new Map<string, Blob>();
// Decode and redraw the image locally, dropping camera location and other EXIF.
async function compress(file: File) {
  if (file.size > 16 * 1024 * 1024 || !['image/jpeg', 'image/png', 'image/webp'].includes(file.type))
    throw Error();
  const source = await createImageBitmap(file);
  try {
    const canvas = document.createElement('canvas'),
      ctx = canvas.getContext('2d');
    if (!ctx) throw Error();
    for (const edge of [1600, 1250, 950, 720]) {
      const k = Math.min(1, edge / Math.max(source.width, source.height));
      canvas.width = Math.round(k * source.width);
      canvas.height = Math.round(k * source.height);
      ctx.fillStyle = 'white';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(source, 0, 0, canvas.width, canvas.height);
      const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.78));
      if (blob && blob.type === 'image/jpeg' && blob.size <= 400000) return blob;
    }
    throw Error();
  } finally {
    source.close();
  }
}
export function Proof({ id }: { id: string }) {
  const { s, t, client } = useApp(),
    dialog = useRef<HTMLDialogElement>(null);
  const [src, picture] = useState(''),
    [message, note] = useState(''),
    [busy, set] = useState(false);
  const path = s.stationId + '/' + id + '.jpg';
  useEffect(
    () => () => {
      if (src) URL.revokeObjectURL(src);
    },
    [src],
  );
  async function access(file?: File) {
    if (busy) return;
    set(true);
    note('');
    try {
      let blob: Blob | undefined;
      if (file) {
        blob = await compress(file);
        if (
          !confirm(
            t('Attach this photo permanently? It cannot be replaced.', 'ఈ ఫోటోని శాశ్వతంగా జత చేయాలా? తర్వాత మార్చలేరు.'),
          )
        )
          return;
        if (client) {
          const { error } = await client.storage
            .from('station-proof')
            .upload(path, blob, { contentType: 'image/jpeg', upsert: false });
          if (error) throw error;
        } else {
          if (training.has(path)) throw Error();
          training.set(path, blob);
        }
      } else if (client) {
        const { data, error } = await client.storage.from('station-proof').download(path);
        if (error || !data) throw Error();
        blob = data;
      } else blob = training.get(path);
      if (!blob || blob.size > 400000 || blob.type !== 'image/jpeg') throw Error();
      picture(URL.createObjectURL(blob));
    } catch {
      note(
        file
          ? t('Upload failed. Check the image or open the existing photo.', 'అప్‌లోడ్ విఫలమైంది. ఫోటో తనిఖీ చేయండి.')
          : t('No accessible photo. You can attach a new one.', 'ఫోటో అందుబాటులో లేదు. కొత్తది జత చేయవచ్చు.'),
      );
    } finally {
      set(false);
    }
  }
  return (
    <>
      <button
        type="button"
        className="link"
        onClick={() => {
          dialog.current?.showModal();
          if (!src) void access();
        }}
      >
        <Paperclip />
        {t('Photo', 'ఫోటో')}
      </button>
      <dialog ref={dialog} className="panel proof">
        <div className="stack">
          <div className="between">
            <h2>{t('Receipt photo', 'రసీదు ఫోటో')}</h2>
            <button aria-label={t('Close', 'మూసివేయి')} onClick={() => dialog.current?.close()}>
              <X />
            </button>
          </div>
          {busy && <p>{t('Working…', 'ప్రాసెస్ అవుతోంది…')}</p>}
          {message && <p>{message}</p>}
          {src ? (
            <img src={src} alt={t('Attached receipt', 'రసీదు')} />
          ) : (
            !busy && (
              <label>
                {t('Attach photo', 'ఫోటో జత చేయండి')}
                <input
                  type="file"
                  accept="image/jpeg,image/png,image/webp"
                  onChange={(e) => {
                    const file = e.target.files?.[0];
                    if (file) void access(file);
                    e.target.value = '';
                  }}
                />
              </label>
            )
          )}
          {!client && (
            <p>{t('Demo only. Use a sample image. Reload clears it.', 'డెమో కోసం మాత్రమే. నమూనా ఫోటో వాడండి.')}</p>
          )}
        </div>
      </dialog>
    </>
  );
}
