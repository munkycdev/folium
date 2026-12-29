// The arrow keys, Escape and a swipe do what the links of a picture do. All of them take the place of
// this picture in the history, so that Back leads to the album at once.
const follow = (id) => document.getElementById(id)?.click();
for (const id of ["before", "after", "close"]) {
  document.getElementById(id)?.addEventListener("click", (event) => {
    if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    event.preventDefault();
    // Somebody who presses Enter on Next can press it again.
    if (id !== "close" && document.activeElement === event.currentTarget && event.detail === 0) sessionStorage.setItem("step", id);
    location.replace(event.currentTarget.href);
  });
}
document.getElementById(sessionStorage.getItem("step"))?.focus();
sessionStorage.removeItem("step");
addEventListener("keydown", (event) => {
  if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
  const id = { ArrowLeft: "before", ArrowRight: "after", Escape: "close" }[event.key];
  if (id) follow(id);
});
let start = null;
addEventListener("touchstart", (event) => {
  start = event.touches.length === 1 ? event.touches[0] : null;
}, { passive: true });
addEventListener("touchend", (event) => {
  if (!start || visualViewport.scale > 1.01) return;
  const end = event.changedTouches[0], across = end.clientX - start.clientX;
  if (Math.abs(across) > 60 && Math.abs(across) > 2 * Math.abs(end.clientY - start.clientY)) follow(across > 0 ? "before" : "after");
  start = null;
}, { passive: true });
