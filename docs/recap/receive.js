import {clearStory,present} from './player.js'
import {covers, save} from './library.js'
import {session, channel, Frames, BookStream} from './transfer.js'

const button = document.querySelector('#receive')
const status = document.querySelector('#status')
const progress = document.querySelector('progress')
const fragment = location.hash
history.replaceState(null, '', location.pathname)
window.addEventListener('hashchange', () => {
  if (location.hash.startsWith('#ehon-transfer:')) location.reload()
})

if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register('./sw.js').catch(() => {
    document.querySelector('#offline').textContent = 'オフラインでの再表示は利用できません。'
  })
}

try {
  if (!navigator.bluetooth || !crypto.subtle) {
    button.hidden = true
    document.querySelector('#storage').classList.add('saved-only')
    throw Error('AndroidはChromeで開いてください。iPhoneは園のテスト参加者向けです。TestFlightで「絵本まとめ」のApp Clipを開き、そこからQRコードを読み取ってください。')
  }
  if (fragment) await ready(fragment)
  else {
    if (!window.BarcodeDetector || !(await BarcodeDetector.getSupportedFormats()).includes('qr_code')) {
      button.hidden = true
      throw Error('スマートフォンのカメラで園のiPadのQRコードを読み取り、Chromeで開いてください。')
    }
    status.textContent = '園のiPadで絵本まとめのQRコードを表示してください。'
    button.textContent = 'QRコードを読み取る'
    button.disabled = false
    button.onclick = scan
  }
} catch (error) {
  status.textContent = error.message
}

async function ready(hash) {
  const ticket = await session(hash)
  status.textContent = 'Bluetoothをオンにして、近くのiPadを選んでください。'
  button.textContent = 'iPadを選んで受け取る'
  button.disabled = false
  button.onclick = () => receive(ticket)
}

async function scan() {
  const video = document.querySelector('video')
  button.disabled = true
  try {
    const detector = new BarcodeDetector({formats:['qr_code']})
    video.srcObject = await navigator.mediaDevices.getUserMedia({video:{facingMode:'environment'}})
    video.hidden = false
    await video.play()
    status.textContent = 'iPadのQRコードにカメラを向けてください。'
    const end = performance.now() + 120000
    while (!document.hidden && performance.now() < end) {
      const codes = await detector.detect(video)
      const code = codes.find(item => item.rawValue.startsWith('https://takuyaaaaaaahaaaaaa.github.io/PictureBookLendingApp/recap/#ehon-transfer:1:'))
      if (code) return await ready(new URL(code.rawValue).hash)
      await new Promise(resolve => setTimeout(resolve, 150))
    }
    status.textContent = '新しいQRコードでもう一度お試しください。'
  } catch (error) {
    status.textContent = 'カメラの許可とQRコードを確認してください（' + error.name + '）。'
  } finally {
    video.srcObject?.getTracks().forEach(track => track.stop())
    video.srcObject = null
    video.hidden = true
    button.disabled = false
  }
}

async function receive(ticket) {
  button.disabled = true
  let device, timer, characteristic, done = false
  const frames = new Frames()
  const stream = new BookStream(ticket)
  let queue = Promise.resolve()
  const images = []
  let complete = false
  const records = document.querySelector('#records')
  records.inert = true
  const finish = message => {
    if (done) return
    done = true
    clearTimeout(timer)
    records.inert = false
    if (!complete) clearStory()
    characteristic?.removeEventListener('characteristicvaluechanged', onFrame)
    device?.removeEventListener('gattserverdisconnected', disconnected)
    device?.gatt.disconnect()
    status.textContent = message
    progress.hidden = true
    button.textContent = '別の記録を受け取る'
    button.onclick = () => location.reload()
    button.disabled = false
  }
  const retry = '新しいQRコードでやり直してください。'
  let started
  function onFrame(event) {
    if (done) return
    try {
      const fraction = frames.append(event.target.value)
      const used = frames.used
      const percent = Math.floor(fraction*100)
      if (percent !== Math.floor(progress.value*100)) {
        progress.value = fraction
        status.textContent = 'iPadの近くで受信中… ' + percent + '%'
      }
      if (fraction === 1) characteristic.removeEventListener('characteristicvaluechanged', onFrame)
      // Notifications can arrive while the previous batch is being decrypted.
      queue = queue.then(() => consume(used)).catch(() => finish('受信データを復元できませんでした。' + retry))
    } catch {
      finish('データが欠けています。' + retry)
    }
  }
  async function consume(used) {
    if (done) return
    await stream.drain(frames.data, used, async part => {
      const decoded = await covers(part.books)
      if (done) return
      part.indices.forEach((slot,i) => { images[slot] = decoded[i] })
      present(part)
      if (part.offset === 0) {
        window.scrollTo(0,0)
        console.info('上位3冊の受信完了', Math.round(performance.now() - started), 'ms')
      }
    })
    if (done || used !== frames.data.length) return
    const {books,receipt} = await stream.complete(frames.data)
    if (done) return
    clearTimeout(timer)
    complete = true
    device.removeEventListener('gattserverdisconnected', disconnected)
    const seconds = ((performance.now() - started) / 1000).toFixed(2)
    const saved = await save(books, images)
    const result = images.length + '冊 ・ ' + seconds + '秒　' +
      (saved ? '保存しました。おうちでも見られます。' : '保存できませんでした。')
    try {
      await characteristic.writeValueWithResponse(receipt)
      finish(result)
    } catch {
      finish(result + '（iPadへの完了通知は未確認）')
    }
  }
  const disconnected = () => finish('接続が切れました。' + retry)
  try {
    device = await navigator.bluetooth.requestDevice({filters:[{services:[ticket.service]}]})
    device.addEventListener('gattserverdisconnected', disconnected)
    timer = setTimeout(() => finish('時間切れです。' + retry), 120000)
    status.textContent = 'iPadに接続しています…'
    clearStory()
    document.querySelector('#story').hidden = false
    window.scrollTo(0,0)
    const server = await device.gatt.connect()
    if (done) return server.disconnect()
    const service = await server.getPrimaryService(ticket.service)
    characteristic = await service.getCharacteristic(channel)
    characteristic.addEventListener('characteristicvaluechanged', onFrame)
    await characteristic.startNotifications()
    if (done) return
    status.textContent = '受信中です。画面を開いたままにしてください。'
    progress.hidden = false
    started = performance.now()
    await characteristic.writeValueWithResponse(ticket.request)
  } catch (error) {
    if (!device) {
      records.inert = false
      button.disabled = false
      status.textContent = 'iPadが選択されていません。Bluetoothと権限を確認してください。'
    } else finish('接続できませんでした（' + error.name + '）。' + retry)
  }
}
