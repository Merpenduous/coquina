// The photos for Snap a recipe (the app's SnapScreen photo work, done here with a canvas): each picked photo turned a
// quarter at a time and cropped (left, top, right, bottom as 0..1 of the turned photo), then shrunk to Claude's native
// size (1568 px on the long side) as a JPEG of quality 80, the way the app's Intake.prepareJpeg sends it. Redrawing drops
// the photo's metadata (GPS included). The size sums are pure, so node --test checks them.

export const FULL_CROP = [0, 0, 1, 1];

/** The photo's size once turned [turns] quarter turns clockwise. */
export const turnedSize = (w, h, turns) => (turns % 2 === 1 ? { w: h, h: w } : { w, h });

/** The part of the turned photo kept by [crop], in pixels, and the size it is drawn at so its long side is at most
 *  [side] (never scaled up). */
export function cropBox(w, h, turns, crop, side) {
  const t = turnedSize(w, h, turns);
  const [l, tp, r, b] = crop;
  const x = Math.round(l * t.w);
  const y = Math.round(tp * t.h);
  const cw = Math.max(1, Math.round(r * t.w) - x);
  const ch = Math.max(1, Math.round(b * t.h) - y);
  const scale = Math.min(1, side / Math.max(cw, ch));
  return { x, y, w: cw, h: ch, outW: Math.max(1, Math.round(cw * scale)), outH: Math.max(1, Math.round(ch * scale)), scale };
}

/** Draws [bitmap] turned [turns] quarter turns clockwise at the origin of [ctx] (already scaled and moved). */
function drawTurned(ctx, bitmap, turns) {
  const { width: w, height: h } = bitmap;
  const q = ((turns % 4) + 4) % 4;
  if (q === 1) { ctx.translate(h, 0); ctx.rotate(Math.PI / 2); } else if (q === 2) { ctx.translate(w, h); ctx.rotate(Math.PI); } else if (q === 3) { ctx.translate(0, w); ctx.rotate(-Math.PI / 2); }
  ctx.drawImage(bitmap, 0, 0);
}

/** A picked file as an ImageBitmap the right way up, or null when this browser can't read it (HEIC on most). */
export async function readBitmap(file) {
  try { return await createImageBitmap(file, { imageOrientation: 'from-image' }); } catch { return null; }
}

/** [bitmap] turned, cropped and shrunk to [side] as a canvas. */
export function drawPrepared(bitmap, turns, crop, side) {
  const box = cropBox(bitmap.width, bitmap.height, turns, crop, side);
  const canvas = document.createElement('canvas');
  canvas.width = box.outW;
  canvas.height = box.outH;
  const ctx = canvas.getContext('2d');
  ctx.fillStyle = '#ffffff';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.scale(box.scale, box.scale);
  ctx.translate(-box.x, -box.y);
  drawTurned(ctx, bitmap, turns);
  return canvas;
}

/** The photo ready to send: base64 JPEG (no data: prefix), or null when it can't be made. */
export async function preparedBase64(bitmap, turns, crop, side, quality) {
  const canvas = drawPrepared(bitmap, turns, crop, side);
  const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', quality));
  if (!blob) return null;
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
}
