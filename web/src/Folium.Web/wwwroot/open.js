// An invitation can be a link with the code behind the #, which browsers send to nobody. It is taken out of the
// address, so that it stays in no history, and opens the album at once. The page may be open already when the
// link is used: then only the part behind the # changes.
const open = () => {
  const code = location.hash.slice(1);
  if (!code) return;
  history.replaceState(null, "", location.pathname);
  const field = document.getElementById("code");
  field.value = code;
  field.form.requestSubmit();
};
addEventListener("hashchange", open);
open();
