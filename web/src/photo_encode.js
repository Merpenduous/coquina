// A recipe photo picked on the website, made the way the app makes the copy it backs up (coquina-app
// apps/mobile/src/services/photoBackup.ts jpegPhotoEncoder): a fresh JPEG of at most 1600 px on the long side, aiming
// for 150 KB and never over 400 KB, trying the same sizes and quality steps. Redrawing it drops the picture's metadata
// (GPS included) and turns it the right way up. The bytes differ from the phone's (a different JPEG encoder), which
// nothing depends on: the Storage path hashes whatever bytes are uploaded.

const SIDES = [1600, 1280, 1024, 800];
const QUALITIES = [0.82, 0.74, 0.66, 0.58];
const TARGET_BYTES = 150 * 1024;
const MAX_BYTES = 400 * 1024;
/** A file bigger than this isn't read at all (a browser tab can run out of memory decoding it). */
export const MAX_PICK_BYTES = 40 * 1024 * 1024;

/** The sizes to try for a picture whose long side is [largest]: never scaled up, so a small one gets one size. */
export function sidesFor(largest) {
  return [...new Set(SIDES.map((s) => Math.min(s, largest)))];
}

function toBlob(canvas, q) {
  return new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', q));
}

/** [file] (an image the person picked) -> JPEG bytes, or null when this browser can't read it or it won't fit. */
export async function encodeRecipePhoto(file) {
  if (!file || file.size === 0 || file.size > MAX_PICK_BYTES) return null;
  let bitmap;
  try {
    bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
  } catch {
    return null; // not a picture this browser can read (HEIC on most browsers)
  }
  try {
    const { width, height } = bitmap;
    if (width <= 0 || height <= 0) return null;
    const largest = Math.max(width, height);
    let best = null;
    for (const side of sidesFor(largest)) {
      const scale = side / largest;
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(width * scale));
      canvas.height = Math.max(1, Math.round(height * scale));
      const ctx = canvas.getContext('2d');
      // A transparent PNG becomes JPEG on white, not black.
      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      for (const q of QUALITIES) {
        const blob = await toBlob(canvas, q);
        if (!blob) continue;
        if (blob.size <= TARGET_BYTES) return new Uint8Array(await blob.arrayBuffer());
        if (best === null || blob.size < best.size) best = blob;
      }
    }
    return best !== null && best.size <= MAX_BYTES ? new Uint8Array(await best.arrayBuffer()) : null;
  } finally {
    bitmap.close?.();
  }
}
