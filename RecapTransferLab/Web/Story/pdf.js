// One JPEG per physical page. Keep one drawing surface in memory, even for 100 books.
async function recapPDF(images, loans, year = 2026, recipient = '') {
  const canvas = document.createElement('canvas')
  canvas.width = 2100
  canvas.height = 2970
  const ctx = canvas.getContext('2d')
  ctx.scale(10,10) // drawing coordinates in mm
  ctx.textAlign = 'center'
  ctx.textBaseline = 'middle'
  const green = '#173c34', gold = '#b28b44', ink = '#563613'
  const font = size => 'bold '+size+'px "Hiragino Mincho ProN","Yu Mincho",serif'
  function text(value, y, size, color=green, x=105) {
    ctx.fillStyle = color
    ctx.font = font(size)
    ctx.fillText(value,x,y)
  }
  function line(x,y,w,h,color,weight) {
    ctx.strokeStyle = color
    ctx.lineWidth = weight
    ctx.strokeRect(x,y,w,h)
  }
  function frame() {
    ctx.fillStyle = 'white'
    ctx.fillRect(0,0,210,297)
    ctx.fillStyle = '#fdf9ee'
    ctx.fillRect(11,11,188,275)
    line(11,11,188,275,green,2)
    line(15,15,180,267,gold,.45)
  }
  function shield() {
    const metal = ctx.createLinearGradient(51,58,159,205)
    for (const [t,color] of [[0,'#ce9a4f'],[.28,'#fff0c9'],[.65,'#e1bd7d'],[1,'#f9e4b6']]) {
      metal.addColorStop(t,color)
    }
    ctx.fillStyle = ink
    ctx.fillRect(51,59,108,146)
    ctx.fillStyle = metal
    ctx.fillRect(51,58,108,145)
    line(51,58,108,145,gold,.6)
    line(53,60,104,141,'#fff4cd',1)
    for (const side of [-1,1]) {
      ctx.save()
      ctx.translate(105,88)
      ctx.scale(side,1)
      ctx.beginPath()
      ctx.moveTo(0,-6)
      ctx.quadraticCurveTo(5,-11,17,-11)
      ctx.lineTo(17,9)
      ctx.quadraticCurveTo(5,9,0,14)
      ctx.closePath()
      ctx.fillStyle = '#fff5d6'
      ctx.fill()
      ctx.strokeStyle = '#966931'
      ctx.lineWidth = .65
      ctx.stroke()
      ctx.restore()
    }
    text('ねん',109,3,ink,115)
    text(year+' 年',116,8,ink)
    text('ことし',130,3,ink,91)
    text('えほん',130,3,ink,112)
    text('今年、絵本を',136,7,ink)
    text(loans,155,18,ink,100)
    const unit = 100 + ctx.measureText(loans).width/2 + 6
    text('かい',151,3,ink,unit)
    text('回',158,7,ink,unit)
    text('か',169,3,ink,87.5)
    text('借りました。',175,7,ink)
    if (recipient) {
      ctx.fillStyle = ink
      ctx.font = font(6)
      ctx.fillText(recipient+'さん',105,191,96)
    } else text('✦',191,6,ink)
    text('✦　 絵本と過ごした一年 　✦',37,6)
    text('これからも、すてきな絵本に出会えますように。',239,5.4)
    text('えほん',233,2.6,green,105)
    text('であ',233,2.6,green,121.2)
    text('✦',260,6,gold)
  }
  const pages = []
  async function capture() {
    const blob = await new Promise(resolve => canvas.toBlob(resolve,'image/jpeg',.95))
    if (!blob) throw Error('Page unavailable')
    pages.push(blob)
  }
  frame()
  shield()
  await capture()
  const count = Math.ceil(images.length/25)
  for (let i=0; i<count; i++) {
    frame()
    text('今年読んだ絵本',32,7)
    const books = images.slice(i*25,i*25+25)
    await Promise.all(books.map(img=>img.decode()))
    const cols = Math.ceil(Math.sqrt(books.length)), rows = Math.ceil(books.length/cols)
    const w = 166/cols, h = 218/rows
    books.forEach((img,j)=>{
      const scale = Math.min((w-4)/img.naturalWidth,(h-4)/img.naturalHeight)
      const width = img.naturalWidth*scale, height = img.naturalHeight*scale
      const row = Math.floor(j/cols), n = Math.min(cols,books.length-row*cols)
      ctx.drawImage(img,105+(j%cols-(n-1)/2)*w-width/2,45+(row+.5)*h-height/2,width,height)
    })
    text((i+1)+'  /  '+count,272,4.5)
    await capture()
  }
  return imagePDF(pages,canvas.width,canvas.height)
}

// Only ASCII structural tokens and binary JPEG streams. Offsets are byte positions.
function imagePDF(pages,width,height) {
  const parts = [], offsets = [0]
  let size = 0
  function write(data) {
    parts.push(data)
    size += typeof data === 'string' ? data.length : data.size
  }
  function object(body,stream) {
    offsets.push(size)
    write((offsets.length-1)+' 0 obj\n<< '+body)
    if (stream) {
      write(' /Length '+stream.size+' >>\nstream\n')
      write(stream)
      write('\nendstream')
    } else write(' >>')
    write('\nendobj\n')
  }
  write('%PDF-1.4\n')
  object('/Type /Catalog /Pages 2 0 R')
  object('/Type /Pages /Count '+pages.length+' /Kids ['+pages.map((_,i)=>(4+i*2)+' 0 R').join(' ')+']')
  const pageWidth = 595.276, pageHeight = 841.89
  object('',new Blob([`q ${pageWidth} 0 0 ${pageHeight} 0 0 cm /Cover Do Q`]))
  pages.forEach((jpeg,i)=>{
    object('/Type /Page /Parent 2 0 R /MediaBox [0 0 '+pageWidth+' '+pageHeight+'] /Contents 3 0 R /Resources << /XObject << /Cover '+(5+i*2)+' 0 R >> >>')
    object('/Type /XObject /Subtype /Image /Width '+width+' /Height '+height+' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode',jpeg)
  })
  const xref = size
  write('xref\n0 '+offsets.length+'\n0000000000 65535 f \n')
  for (const offset of offsets.slice(1)) write(String(offset).padStart(10,'0')+' 00000 n \n')
  write('trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+xref+'\n%%EOF\n')
  return new Blob(parts,{type:'application/pdf'})
}
