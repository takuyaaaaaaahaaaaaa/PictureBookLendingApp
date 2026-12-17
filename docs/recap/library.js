import {clearStory,replay} from './player.js'
const list = document.querySelector('#records')
const notice = document.querySelector('#notice')
const gallery = document.querySelector('section')
const heading = document.querySelector('#selected')
const format = new Intl.DateTimeFormat('ja-JP', {dateStyle:'short', timeStyle:'medium'})
const label = record => {
  const name = record.books.find(book=>book.recipientName)?.recipientName
  return (name ? name+'さん ・ ' : '') + format.format(record.date) + ' ・ ' + record.books.length + '冊'
}

const database = new Promise((resolve, reject) => {
  const request = indexedDB.open('ehon-lending-recap', 1)
  request.onupgradeneeded = () => request.result.createObjectStore('records', {keyPath:'id'})
  request.onsuccess = () => resolve(request.result)
  request.onerror = () => reject(request.error)
})

async function run(mode, action) {
  const db = await database
  return new Promise((resolve, reject) => {
    const tx = db.transaction('records', mode)
    const request = action(tx.objectStore('records'))
    tx.oncomplete = () => resolve(request.result)
    tx.onabort = () => reject(tx.error)
  })
}

export async function covers(books) {
  return Promise.all(books.map(async book => {
    const image = new Image()
    image.alt = '絵本 ' + book.id
    image.src = 'data:image/' + (book.cover.startsWith('UklG') ? 'webp' : 'jpeg') + ';base64,' + book.cover
    await image.decode()
    return image
  }))
}

function show(record, images) {
  heading.textContent = label(record)
  gallery.dataset.id = record.id
  gallery.replaceChildren(...images)
}

export async function save(books, images) {
  const record = {id:crypto.randomUUID(), date:Date.now(), books}
  show(record, images)
  try {
    await run('readwrite', store => store.add(record))
    notice.textContent = 'この端末に保存しました。'
    await refresh()
    return true
  } catch {
    notice.textContent = '保存できませんでした。今だけ表示できます。'
  }
}

async function remove(record) {
  if (!confirm(label(record) + 'をこの端末から削除しますか？ 元に戻せません。')) return
  try {
    await run('readwrite', store => store.delete(record.id))
    if (gallery.dataset.id === record.id) {
      clearStory()
      gallery.replaceChildren()
      heading.textContent = ''
      delete gallery.dataset.id
    }
    notice.textContent = '記録を削除しました。'
    await refresh()
  } catch {
    notice.textContent = '削除できませんでした。'
  }
}

async function refresh() {
  try {
    const records = await run('readonly', store => store.getAll())
    list.replaceChildren()
    if (!records.length) list.textContent = 'まだ保存した記録はありません。'
    for (const record of records.sort((a,b) => b.date - a.date)) {
      const row = document.createElement('li')
      const open = document.createElement('button')
      open.textContent = label(record)
      open.onclick = async () => {
        try {
          const images = await covers(record.books)
          if (row.isConnected) {
            show(record, images)
            replay(record.books)
          }
        } catch {
          notice.textContent = 'この記録の表紙を読み込めませんでした。'
        }
      }
      const del = document.createElement('button')
      del.textContent = '削除'
      del.setAttribute('aria-label', label(record) + 'を削除')
      del.onclick = () => remove(record)
      row.append(open, del)
      list.append(row)
    }
  } catch {
    notice.textContent = '保存した記録を読み込めませんでした。'
  }
}

refresh()
