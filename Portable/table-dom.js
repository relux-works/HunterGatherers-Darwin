export function el(tag, css, text) {
  const node = document.createElement(tag);
  if (css) node.className = css;
  if (text !== undefined) node.textContent = text;
  return node;
}
export function label(node, text) {
  if (node.textContent !== text) node.textContent = text;
}
