export function el(tag, css, text) {
  const node = document.createElement(tag);
  if (css) node.className = css;
  if (text !== undefined) node.textContent = text;
  return node;
}
export function label(node, text) {
  if (node.textContent !== text) node.textContent = text;
}

// Keep the same DOM nodes, labels and listeners on engines predating Element.replaceChildren.
export function replaceChildren(parent, ...children) {
  if (typeof parent.replaceChildren === 'function') {
    parent.replaceChildren(...children);
    return;
  }
  const fragment = document.createDocumentFragment();
  fragment.append(...children);
  parent.textContent = '';
  parent.appendChild(fragment);
}
