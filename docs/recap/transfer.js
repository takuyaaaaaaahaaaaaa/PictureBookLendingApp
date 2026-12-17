const bytes = text => new TextEncoder().encode(text)
export const channel = 'be266475-856a-4887-9b5b-b18a729fe800'

export async function session(fragment) {
  const match = /^#ehon-transfer:1:([A-Za-z0-9+/]{43}=)$/.exec(fragment)
  if (!match) throw Error('新しいQRコードを読み取ってください。')
  const raw = Uint8Array.from(atob(match[1]), c => c.charCodeAt(0))
  const api = crypto.subtle
  const key = await api.importKey('raw', raw, {name:'HMAC', hash:'SHA-256'}, false, ['sign'])
  const sign = data => api.sign('HMAC', key, data)
  const aes = await api.importKey('raw', raw, 'AES-GCM', false, ['decrypt'])
  const id = new Uint8Array(await sign(bytes('service')), 0, 16)
  const hex = Array.from(id, b => b.toString(16).padStart(2, '0')).join('')
  return {
    service: hex.replace(/^(........)(....)(....)(....)(............)$/, '$1-$2-$3-$4-$5'),
    request: await sign(bytes('start:2')),
    async open(data, onBatch) {
      const stream = new BookStream(this)
      await stream.drain(data, data.length, onBatch)
      return stream.complete(data)
    },
    async decrypt(data) {
      const plain = await api.decrypt({name:'AES-GCM', iv:data.subarray(0,12)}, aes, data.subarray(12))
      return JSON.parse(new TextDecoder().decode(plain))
    },
    async receipt(data) {
      const hash = new Uint8Array(await api.digest('SHA-256', data))
      return sign(new Uint8Array([...bytes('received'), ...hash]))
    }
  }
}

export class BookStream {
  cursor = 0
  ids = new Set()
  constructor(ticket) { this.ticket = ticket }

  async drain(data, used, onBatch) {
    const header = new DataView(data.buffer, data.byteOffset, data.length)
    while (this.cursor + 4 <= used) {
      const size = header.getUint32(this.cursor)
      const end = this.cursor + 4 + size
      if (size < 28 || end > data.length) throw Error('Invalid batch size')
      if (end > used) return
      const part = await this.ticket.decrypt(data.subarray(this.cursor + 4, end))
      const {total, offset, books, indices} = part
      if (!Number.isInteger(total) || total < 1 || total > 100 ||
          offset !== this.ids.size || !Array.isArray(books) || !Array.isArray(indices) ||
          books.length !== Math.min(offset ? 6 : 3, total - offset) ||
          indices.length !== books.length || (this.books && total !== this.books.length) ||
          (end === data.length) !== (offset + books.length === total)) throw Error('Invalid batch')
      this.books ??= new Array(total)
      books.forEach((book,i) => {
        const index = indices[i]
        if (!Number.isInteger(index) || index < 0 || index >= total || this.books[index] ||
            !Number.isSafeInteger(book.id) || this.ids.has(book.id) || !book.cover ||
            !Number.isInteger(book.day) || book.day < 1 || book.day > 366 ||
            (book.repeatDays != null && (!Array.isArray(book.repeatDays) ||
              !book.repeatDays.every(day => Number.isInteger(day) && day >= 1 && day <= 366)))) throw Error('Invalid book')
        this.ids.add(book.id)
        this.books[index] = book
      })
      this.cursor = end
      await onBatch?.(part)
    }
  }

  async complete(data) {
    if (!this.books || this.ids.size !== this.books.length || this.cursor !== data.length) {
      throw Error('Incomplete transfer')
    }
    return {books:this.books, receipt:await this.ticket.receipt(data)}
  }
}

export class Frames {
  used = 0
  append(view) {
    const length = view.getUint32(0)
    const size = view.byteLength - 8
    if (size <= 0 || length > 4 * 1024 * 1024 || this.used + size > length ||
        view.getUint32(4) !== this.used || (this.data && this.data.length !== length)) {
      throw Error('データが欠けています。新しいQRコードでやり直してください。')
    }
    this.data ??= new Uint8Array(length)
    this.data.set(new Uint8Array(view.buffer, view.byteOffset + 8, size), this.used)
    this.used += size
    return this.used / length
  }
}
