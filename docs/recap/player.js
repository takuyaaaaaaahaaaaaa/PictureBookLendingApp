const frame = document.querySelector('#story')
let pending = []
let loaded = false
frame.addEventListener('load', () => {
  loaded = typeof frame.contentWindow.addBatch === 'function'
  if (loaded) {
    pending.forEach(part => frame.contentWindow.addBatch(part))
    pending = []
  }
})

export function clearStory() {
  pending = []
  loaded = false
  frame.hidden = true
  frame.src = './Story/index.html'
}

export function present(part) {
  frame.hidden = false
  if (loaded) frame.contentWindow.addBatch(part)
  else pending.push(part)
}

export function replay(books) {
  clearStory()
  const order = books.map((_,i) => i).sort((a,b) =>
    (books[b].repeatDays?.length || 0) - (books[a].repeatDays?.length || 0))
  const top = order.slice(0,3)
  const rest = books.map((_,i) => i).filter(i => !top.includes(i))
  for (const indices of [top,rest]) {
    if (indices.length) present({total:books.length,indices,books:indices.map(i => books[i])})
  }
  frame.scrollIntoView({block:'start'})
}
clearStory()
