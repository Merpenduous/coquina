// The photo on Add a recipe's form (parity audit P31 / the app's Check screen): Add a photo / Change photo / Remove
// photo with a preview, before the recipe is saved, instead of only through Edit afterwards. A picked photo is made as
// the recipe page's editor makes it (photo_encode.js, the app's photo backup copy) and uploaded to the app's photoRef
// path on save (views/add.js). A snapped recipe starts with its first photo, as the app keeps the original.
// [src] is the draft (ui.draft): src._photo holds the choice (JPEG bytes, or 'remove'), src._photoFile a snapped photo
// still to be made into one.
import { h, toast, letterTile } from '../dom.js';

export function photoRow(src, titleOf) {
  const tile = h('div.edit-photo');
  const file = h('input', { type: 'file', accept: 'image/*', hidden: true, 'aria-hidden': 'true', tabindex: '-1' });
  const pickBtn = h('button.btn.ghost.small', { type: 'button', onclick: () => file.click() });
  const removeBtn = h('button.btn.ghost.small', { type: 'button', onclick: () => { src._photo = 'remove'; show(); } }, 'Remove photo');
  let url = null;
  const has = () => src._photo instanceof Uint8Array || (src._photo !== 'remove' && !!src.photo) || !!src._photoFile;
  const show = () => {
    if (url) { URL.revokeObjectURL(url); url = null; }
    if (src._photo instanceof Uint8Array) {
      url = URL.createObjectURL(new Blob([src._photo], { type: 'image/jpeg' }));
      tile.replaceChildren(h('img', { src: url, alt: '' }));
    } else if (src._photo !== 'remove' && src.photo) {
      tile.replaceChildren(h('img', { src: src.photo, alt: '', referrerpolicy: 'no-referrer' }));
    } else {
      tile.replaceChildren(letterTile(titleOf() || '?'));
    }
    pickBtn.textContent = has() ? 'Change photo' : 'Add a photo';
    pickBtn.disabled = false;
    removeBtn.hidden = !has();
  };
  const use = async (f) => {
    pickBtn.disabled = true;
    pickBtn.textContent = 'Adding photo…';
    const { encodeRecipePhoto } = await import('../photo_encode.js');
    const bytes = await encodeRecipePhoto(f);
    if (bytes) src._photo = bytes;
    else toast("That picture can't be used. Try a JPEG or PNG photo.");
    show();
  };
  file.addEventListener('change', () => {
    const f = file.files?.[0];
    file.value = '';
    if (f) use(f);
  });
  show();
  if (src._photoFile) {
    const f = src._photoFile;
    delete src._photoFile;
    use(f);
  }
  return h('div.row.edit-photo-row.add-photo-row', { 'data-photo-row': '' }, tile, h('div.edit-photo-buttons', pickBtn, removeBtn, file));
}
