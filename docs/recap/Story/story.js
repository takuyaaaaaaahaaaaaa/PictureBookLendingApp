(() => {
  const root = document.querySelector('#book-gift')
  const find = selector => root.querySelector(selector)
  const reader = find('article')
  const stage = find('.stage')
  const paper = find('.paper')
  const caption = find('.caption')
  const preparing = find('.preparing')
  const progress = find('.preparing progress')
  const books = find('.books')
  const crackers = find('.crackers')
  const question = find('.favorite-question')
  const reduced = matchMedia('(prefers-reduced-motion: reduce)')
  const shelf = []
  const featured = []
  const curl = window.webkit?.messageHandlers?.curl
  const heading = find('.paper h2').innerHTML
  const count = book => 1 + (book.repeatDays?.length || 0)
  const title = book => book.title || 'えほん ' + book.id
  let year = 2026, recipient = ''
  let step = 0, total = 0, received = 0, available = 0, cursor = 0
  let sparkFrame, timer, favorite

  function cover(book) {
    const node = document.createElement('div')
    node.className = 'jacket'
    const image = new Image()
    image.draggable = false
    image.alt = title(book)
    image.src = 'data:image/' + (book.cover.startsWith('UklG') ? 'webp' : 'jpeg') + ';base64,' + book.cover
    node.append(image)
    return node
  }

  const ranking = find('.ranking')
  const podium = find('.podium')
  const moreBooks = find('.more-books')
  moreBooks.onclick = () => ranking.scrollTo({
    top: moreBooks.offsetTop + moreBooks.offsetHeight,
    behavior: reduced.matches ? 'instant' : 'smooth'
  })

  function showRanking(items) {
    const others = find('.other-books')
    for (const [index, entry] of items.entries()) {
      const borrowed = shelf.find(book => book.id === entry.shelfID)
      const book = borrowed || entry
      if (!book.cover) continue
      const place = document.createElement('div')
      const label = document.createElement('strong')
      label.textContent = entry.rank + '位'
      if (index < 3) {
        place.className = 'place'
        place.dataset.rank = entry.rank
        place.style.animationDelay = (items[Math.min(2,items.length-1)].rank - entry.rank)*.4 + 's'
        place.append(cover(book), label)
        podium.append(place)
      } else {
        place.className = 'rank-row'
        const name = document.createElement('div')
        name.textContent = title(book)
        place.append(label, cover(book), name)
        others.append(place)
      }
      if (borrowed) {
        const ribbon = document.createElement('span')
        ribbon.innerHTML = 'あなたも<em><ruby>借<rt>か</rt></ruby>りたね！</em>'
        place.prepend(ribbon)
      }
    }
    moreBooks.hidden = !others.childElementCount
  }

  function longestStreak(weeks) {
    let streak = 0, longest = 0, streakBook
    for (const week of [...weeks.keys()].sort((a,b) => a-b)) {
      streak = weeks.has(week-1) ? streak+1 : 1
      if (streak > longest) {
        longest = streak
        streakBook = weeks.get(week)
      }
    }
    return {longest, streakBook}
  }

  function summary() {
    const months = Array.from({length:12}, () => [])
    const date = day => new Date(Date.UTC(year, 0, day))
    const mondayOffset = (date(1).getUTCDay() + 6) % 7
    const weeks = new Map()
    let latestDay = 0, latestBook
    let loans = 0
    for (const book of shelf) {
      for (const day of [book.day, ...(book.repeatDays || [])]) {
        months[date(day).getUTCMonth()].push(book)
        const week = Math.floor((day - 1 + mondayOffset) / 7)
        weeks.set(week, book)
        if (day > latestDay || (day === latestDay && book.id === featured[0].latestBookID)) {
          latestDay = day
          latestBook = book
        }
        loans++
      }
    }
    const busiest = months.reduce((a,b) => a.length >= b.length ? a : b)
    const first = date(shelf[0].day)
    function moment(items, value, text) {
      const row = document.createElement('div')
      row.className = 'moment'
      row.innerHTML = '<div class="souvenir"></div><div><strong></strong><p></p></div>'
      row.firstChild.append(...items.map(cover))
      row.querySelector('strong').innerHTML = value
      row.querySelector('p').textContent = text
      find('.moments').append(row)
    }
    moment([shelf[0]], '<b>'+(first.getUTCMonth()+1)+'</b>月<b>'+first.getUTCDate()+'</b>日', shelf[0].title ? '最初の一冊は『'+title(shelf[0])+'』' : 'はじめて借りた絵本だよ。')
    moment([...new Set(busiest)].slice(0,3), '<b>'+(months.indexOf(busiest)+1)+'</b>月', 'いちばんたくさん絵本を借りた月だよ。')
    const {longest, streakBook} = longestStreak(weeks)
    if (longest >= 3) {
      moment([streakBook], '<b>'+longest+'</b><ruby>週間連続<rt>しゅうかんれんぞく</rt></ruby>！', '毎週、絵本を借りていたね。')
    } else {
      const latest = date(latestDay)
      moment([latestBook], '<b>'+(latest.getUTCMonth()+1)+'</b>月<b>'+latest.getUTCDate()+'</b>日', 'いちばん最近借りた絵本だよ。')
    }
    showRanking(shelf.find(book => book.ranking)?.ranking || [])
    find('.amount').textContent = loans
    find('.award').append(find('.plaque').cloneNode(true))
    for (let i=0; i<total; i+=25) {
      const sheet = document.createElement('div')
      sheet.className = 'certificate'
      sheet.innerHTML = '<h2>今年読んだ絵本　'+(i/25+1)+' / '+Math.ceil(total/25)+'</h2><div class="collection"></div>'
      sheet.lastChild.append(...shelf.slice(i,i+25).map(cover))
      find('.proof').append(sheet)
    }
  }

  // Start the cover early on slow transfers. Complete transfers and replays never wait.
  const waiting = document.querySelector('#waiting')
  let opening, coverShown
  function openCover() {
    clearTimeout(opening)
    waiting.hidden = true
    root.hidden = false
    show(0)
    coverShown()
  }

  window.addBatch = (part, isAppClip = false) => {
    let preview
    if (!total) {
      if (isAppClip) {
        find('.save-note').innerHTML =
          '10<ruby>日間<rt>にちかん</rt></ruby>このApp Clipを<ruby>使<rt>つか</rt></ruby>わないと、<ruby>記録<rt>きろく</rt></ruby>が<ruby>消<rt>き</rt></ruby>えます。' +
          '<br><ruby>残<rt>のこ</rt></ruby>したいときはPDFで<ruby>保存<rt>ほぞん</rt></ruby>してね。'
      }
      total = part.total
      featured.push(...part.books)
      const lead = featured[0]
      if (Number.isInteger(lead.recapYear)) year = lead.recapYear
      recipient = lead.recipientName || ''
      document.title = year + '年の絵本まとめ'
      reader.setAttribute('aria-label',document.title)
      root.querySelectorAll('.recap-year').forEach(node => { node.textContent = year })
      if (recipient) {
        find('.forname').textContent = recipient + 'さんへ'
        find('.recipient').textContent = recipient + 'さん'
      }
      find('.fan').append(...featured.map(cover))
      stage.classList.toggle('few', total <= 3)
      stage.style.setProperty('--count', total)
      preview = new Promise(resolve => { coverShown = resolve })
      opening = setTimeout(openCover, Math.max(0, 10000 - performance.now()))
    }
    received += part.books.length
    if (received === total && root.hidden) openCover()
    if (!waiting.hidden) {
      const message = waiting.querySelector('p')
      if (received >= total * .7) message.textContent = 'もうすぐ、ひらくよ'
      else if (received >= total / 3) message.textContent = 'どんな えほんが あったかな？'
    }
    preparing.hidden = received === total
    progress.max = total
    progress.value = received
    part.indices.forEach((slot,i) => { shelf[slot] = part.books[i] })
    while (shelf[available]) {
      const node = cover(shelf[available])
      node.classList.add('pending')
      if (shelf[available] === featured[0]) favorite = node
      books.append(node)
      if (available % 5 === 0) {
        const rail = document.createElement('div')
        rail.className = 'rail'
        rail.style.top = 'calc('+(1+available/5)*100/3+'% - 10px)'
        find('.shelves').append(rail)
      }
      available++
    }
    if (available === total) {
      summary()
      if (curl) prepareLeaf(window.curlPage)
    }
    if (step === 1) play()
    if (preview) {
      return preview.then(() => Promise.all([...find('.fan').querySelectorAll('img')].map(img => img.decode())))
        .then(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => resolve(true)))))
    }
  }

  function updateScrollPosition() {
    if (step !== 1 || !stage.scrollHeight) return
    const thumb = find('.scroll-track div')
    thumb.style.height = stage.clientHeight/stage.scrollHeight*100+'%'
    thumb.style.top = stage.scrollTop/stage.scrollHeight*100+'%'
    thumb.parentElement.style.visibility = stage.scrollHeight > stage.clientHeight+1 ? 'visible' : 'hidden'
  }

  function describe() {
    if (cursor === total) {
      caption.innerHTML = '<ruby>全部<rt>ぜんぶ</rt></ruby>で<strong>'+total+'</strong><ruby>種類<rt>しゅるい</rt></ruby>の<ruby>本<rt>ほん</rt></ruby>を<ruby>読<rt>よ</rt></ruby>んだよ。'
    } else {
      caption.textContent = cursor ? cursor+' / '+total+' 冊' : '絵本を受け取っています…'
    }
    updateScrollPosition()
  }

  function skip() {
    if (received !== total) return
    clearTimeout(timer)
    while (cursor < available) books.children[cursor++].classList.remove('pending')
    describe()
  }

  function play() {
    if (received !== total) {
      caption.textContent = received+' / '+total+' 冊'
      return
    }
    if (reduced.matches) return skip()
    if (cursor === available) return describe()
    const node = books.children[cursor++]
    node.classList.remove('pending')
    const distance = stage.getBoundingClientRect().right-node.getBoundingClientRect().left+6
    node.animate([{translate:distance+'px 0'},{translate:'0 0'}],
      {duration:cursor<=3 ? 210 : 140,easing:'cubic-bezier(.18,.68,.38,1)'})
    if (node.offsetTop + node.offsetHeight > stage.scrollTop + stage.clientHeight) {
      stage.scrollTop = node.offsetTop + node.offsetHeight - stage.clientHeight + 10
    }
    describe()
    timer = setTimeout(play,cursor<=3 ? 105 : Math.min(55,2100/total))
  }

  function positionFavorite() {
    if (!favorite || !favorite.offsetHeight) return
    const x = (stage.clientWidth-favorite.offsetWidth)/2-favorite.offsetLeft
    const y = (stage.clientHeight-favorite.offsetHeight)/2-favorite.offsetTop
    favorite.style.setProperty('--dx',x+'px')
    favorite.style.setProperty('--dy',y+'px')
    favorite.style.setProperty('--zoom',Math.min(stage.clientHeight*.84/favorite.offsetHeight,stage.clientWidth*.9/favorite.offsetWidth))
  }
  function celebrateFavorite() {
    if (reduced.matches) return;
    const colors = ['#df713d','#ad447d','#3c8d89','#e3a322','#6a5dc2'];
    for (const direction of [1,-1]) {
      for (let i = 0; i < 18; i++) {
        const piece = document.createElement('i');
        piece.style[direction === 1 ? 'left' : 'right'] = '0';
        piece.style.background = colors[i % colors.length];
        crackers.append(piece);
        const distance = direction * crackers.clientWidth * (.22 + Math.random() * .33);
        const rise = 35 + Math.random() * 125;
        const rotation = direction * (180 + Math.random() * 480);
        const pose = (x,y,angle) => 'translate('+x+'px,'+y+'px) rotate('+angle+'deg)';
        piece.animate([
          {transform:pose(0,0,0),opacity:0},
          {transform:pose(distance*.09,-rise*.24,rotation*.15),opacity:1,offset:.09},
          {transform:pose(distance*.76,-rise*.86,rotation*.7),opacity:1,offset:.48},
          {transform:pose(distance,-rise,rotation),opacity:0}
        ], {delay:330 + (i%3)*15,duration:510 + (i%4)*45,fill:'both'}).onfinish = () => piece.remove();
      }
    }
  }
  function fireworks() {
    const canvas = find('canvas');
    const ctx = canvas.getContext('2d');
    const w = canvas.clientWidth;
    const h = canvas.clientHeight;
    canvas.width = w*2;
    canvas.height = h*2;
    ctx.scale(2,2);
    if (reduced.matches) return;
    const bursts = [[.16,.29,0,'#b46a22'],[.85,.37,150,'#ae5051'],[.58,.15,345,'#ac7621']];
    const start = performance.now();
    function draw(now) {
      ctx.clearRect(0,0,w,h);
      for (const [left,top,delay,color] of bursts) {
        const time = now-start-delay;
        if (time < 0) continue;
        const x = left*w;
        const y = top*h;
        ctx.fillStyle = color;
        if (time < 540) {
          for(let j=0;j<15;j++) {
            const t = Math.max(0,(time-j*7)/540);
            ctx.globalAlpha = 1-j/15;
            ctx.beginPath();
            ctx.arc(x,y+(h-y)*(1-t)**1.65,2.2-j*.11,0,2*Math.PI);
            ctx.fill();
          }
        } else {
          const t = (time-540)/850;
          if (t>1) continue;
          for(let j=0;j<40;j++) {
            const angle = j*Math.PI/20;
            const r = (j%2 ? 44 : 68)*(1-(1-t)**3);
            ctx.globalAlpha = (1-t*t)*(.7+.3*Math.cos(j+time/64));
            ctx.beginPath();
            ctx.arc(x+Math.sin(angle)*r,y+Math.cos(angle)*r+26*t*t,2.1-t,0,Math.PI*2);
            ctx.fill();
          }
        }
      }
      if (now-start < 1800) sparkFrame = requestAnimationFrame(draw);
    }
    sparkFrame = requestAnimationFrame(draw);
  }
  find('.question-hint').onclick = () => navigate(1)

  // A preloaded leaf must not reveal the winners or start the fireworks mid-turn.
  function prepareLeaf(page) {
    const freeze = document.createElement('style')
    freeze.textContent = '#book-gift * { transition:none!important; animation-play-state:paused!important }'
    document.head.append(freeze)
    if (page === 1) reader.dataset.step = 1
    else if (page !== 0) show(page)
    cancelAnimationFrame(sparkFrame)
    window.enterPage = from => {
      freeze.remove()
      if (page === 1) {
        if (from === 0) {
          step = 0
          show(1)
        } else show(2)
      } else if (!find('.last').hidden) fireworks()
    }
    window.leavePage = () => {
      cancelAnimationFrame(sparkFrame)
      clearTimeout(timer)
      if (page === 1 && step === 1) {
        for (const node of books.children) node.classList.add('pending')
        caption.textContent = ''
      }
    }
    curl.postMessage('ready')
  }

  // Only the adjacent section is exposed during a drag. Commit the real page
  // change on release, so cancelled turns never start fireworks or reset scroll.
  const webTurns = !window.webkit?.messageHandlers?.printRecap
  if (webTurns) {
    reader.classList.add('web-turns')
    // Keep each page mounted so a cancelled turn preserves its scroll position.
    for (const section of reader.querySelectorAll('section')) {
      const mask = document.createElement('div')
      mask.className = 'leaf-mask'
      section.before(mask)
      mask.append(section)
    }
  }
  const lastPage = () => podium.childElementCount ? 5 : 4
  const withinShelf = direction => step === 1 && direction > 0 || step === 2 && direction < 0
  const pageDots = index => index === 0 ? '←　左にスワイプ' : '● '.repeat(index+1)+'○ '.repeat(lastPage()-index)
  let turn

  function beginTurn(direction) {
    const target = step + direction
    if (!webTurns || reduced.matches || !question.hidden || received !== total ||
        target < 0 || target > lastPage() || withinShelf(direction)) return
    const section = target === lastPage() ? find('.last') :
      [find('.front'),paper,paper,find('.memories'),find('.popular')][target]
    const fold = document.createElement('div')
    fold.className = 'fold'
    fold.ariaHidden = 'true'
    const footer = document.createElement('footer')
    footer.className = 'next-dots'
    footer.ariaHidden = 'true'
    footer.textContent = pageDots(target)
    const mask = section.parentElement
    turn = {target, direction, section, mask, fold, footer, progress:0, hidden:section.hidden, width:reader.clientWidth}
    mask.append(footer)
    reader.append(fold)
    section.hidden = false
    mask.classList.add('turning')
    drawTurn(0)
  }

  // Counter-translate the content so only the edge moves across the page.
  function turnFrame(p) {
    const {direction} = turn
    const shift = direction * (1-p) * 100
    const edge = direction > 0 ? shift : 100+shift
    const bend = direction * Math.sin(p*Math.PI)
    return {
      mask:'translateX('+shift+'%)',
      content:'translateX('+(-shift)+'%)',
      fold:'translateX('+edge+'%) skewX('+bend*2+'deg) scaleX('+bend+')'
    }
  }

  function drawTurn(progress) {
    const {mask, section, footer, fold} = turn
    turn.progress = Math.max(0,Math.min(1,progress))
    const frame = turnFrame(turn.progress)
    mask.style.transform = frame.mask
    section.style.transform = footer.style.transform = frame.content
    fold.style.transform = frame.fold
  }

  async function finishTurn(commit) {
    const {section, mask, fold, footer, target, hidden, progress} = turn
    turn.finishing = true
    const distance = (commit ? 1 : 0) - progress
    // Let the compositor settle the turn independently of JS and book animations.
    const timing = {duration:140 + 320*Math.abs(distance), easing:'ease-in-out'}
    const frames = [0,.25,.5,.75,1].map(t => turnFrame(progress + distance*t))
    const content = {transform:frames.map(f => f.content)}
    const animations = [
      section.animate(content,timing),
      footer.animate(content,timing),
      fold.animate({transform:frames.map(f => f.fold)},timing),
      mask.animate({transform:frames.map(f => f.mask)},timing)
    ]
    try {
      await Promise.all(animations.map(animation => animation.finished))
    } catch (error) {
      if (error.name !== 'AbortError') throw error
      animations.forEach(animation => animation.cancel())
      return
    } finally {
      mask.style.transform = section.style.transform = ''
      mask.classList.remove('turning')
      section.hidden = hidden
      footer.remove()
      fold.remove()
      turn = null
    }
    if (commit) show(target)
  }

  function navigate(direction) {
    if (turn) return
    if (!question.hidden) {
      question.hidden = true
      paper.inert = false
      if (direction > 0) show(2)
      return
    }
    if (step === 1 && direction > 0 && received === total && !reduced.matches) {
      skip()
      const repeats = count(featured[0]) > 1
      find('.question-repeat').hidden = !repeats
      find('.question-first').hidden = repeats
      paper.inert = true
      question.hidden = false
      return
    }
    if (curl && !withinShelf(direction)) {
      curl.postMessage(direction)
      return
    }
    beginTurn(direction)
    if (turn) finishTurn(true)
    else show(step+direction)
  }

  function show(target) {
    const last = lastPage()
    if (root.hidden || target < 0 || target > last) return
    if (target >= 2 && received !== total) return
    const old = step
    clearTimeout(timer)
    cancelAnimationFrame(sparkFrame)
    crackers.replaceChildren()
    if (target < 3) {
      stage.classList.remove('focused')
      favorite?.classList.remove('picked')
    }
    reader.dataset.step = step = target
    paper.style.visibility = step >= 3 ? 'hidden' : 'visible'
    paper.inert = step === 0 || step >= 3
    find('.memories').hidden = step !== 3
    find('.popular').hidden = step !== 4 || step === last
    if (step === 4 && old === 3) ranking.scrollTop = 0
    find('.last').hidden = step !== last
    find('footer').textContent = pageDots(step)
    if (step === 1) {
      find('.paper h2').innerHTML = heading
      if (old === 0) {
        cursor = stage.scrollTop = 0
        for (const node of books.children) node.classList.add('pending')
        play()
      } else skip()
    }
    if (step === 2) {
      skip()
      const best = featured[0]
      const repeats = count(best)>1
      find('.paper h2').innerHTML = repeats ? 'たくさん<ruby>借<rt>か</rt></ruby>りた<ruby>絵本<rt>えほん</rt></ruby>' : '<ruby>最初<rt>さいしょ</rt></ruby>に<ruby>借<rt>か</rt></ruby>りた<ruby>絵本<rt>えほん</rt></ruby>'
      caption.textContent = best.title ? '『'+best.title+'』' : 'このえほん'
      if (repeats) caption.insertAdjacentHTML('beforeend','を<strong>'+count(best)+'</strong><ruby>回<rt>かい</rt></ruby><ruby>借<rt>か</rt></ruby>りたね。')
      stage.scrollTop = 0
      positionFavorite()
      stage.classList.add('focused')
      favorite.classList.add('picked')
      celebrateFavorite()
    }
    if (step === last) fireworks()
  }

  const save = find('.save')
  save.onclick = async () => {
    save.disabled = true
    const label = save.innerHTML
    save.textContent = 'PDFを準備中…'
    const native = window.webkit?.messageHandlers?.printRecap
    try {
      const pdf = await recapPDF([...books.querySelectorAll('img')],find('.amount').textContent, year, recipient)
      if (native) {
        const reader = new FileReader()
        reader.onload = () => native.postMessage(reader.result.split(',')[1])
        reader.readAsDataURL(pdf)
      } else {
        const link = document.createElement('a')
        link.download = year + '-ehon-A4.pdf'
        link.href = URL.createObjectURL(pdf)
        link.click()
        setTimeout(() => URL.revokeObjectURL(link.href),60000)
      }
    } catch {
      if (native) native.postMessage(null)
      else window.print()
    } finally {
      save.innerHTML = label
      save.disabled = false
    }
  }
  function pauseForBrowsing() { if (step === 1) skip() }
  stage.addEventListener('wheel',pauseForBrowsing,{passive:true})
  stage.addEventListener('touchmove',pauseForBrowsing,{passive:true})
  stage.addEventListener('scroll',updateScrollPosition)
  new ResizeObserver(() => {
    updateScrollPosition()
    if (step === 2) positionFavorite()
  }).observe(stage)
  let origin;
  reader.onpointerdown = event => {
    if (turn || !event.isPrimary || event.target.closest('button')) return;
    const scroller = event.target.closest('.ranking, [data-step="1"] .stage');
    if (event.pointerType !== 'touch') reader.setPointerCapture(event.pointerId);
    origin = {pointerId:event.pointerId,clientX:event.clientX,clientY:event.clientY,scroller,top:scroller?.scrollTop};
  };
  reader.onpointermove = event => {
    if (origin?.pointerId !== event.pointerId) return;
    const dx = event.clientX-origin.clientX;
    const dy = event.clientY-origin.clientY;
    if (!origin.dragging && !turn && Math.abs(dx)>8 && Math.abs(dx)>Math.abs(dy)*1.25) {
      beginTurn(dx<0?1:-1)
    }
    if (turn) {
      drawTurn(-turn.direction*dx/turn.width)
      return
    }
    if (!origin.scroller || event.pointerType === 'touch') return
    if (!origin.dragging) {
      if (Math.abs(dy)<6 || Math.abs(dy)<=Math.abs(dx)) return;
      pauseForBrowsing();
      origin.dragging = true;
      origin.scroller.classList.add('dragging');
    }
    origin.scroller.scrollTop = origin.top-dy;
  };
  function endGesture() {
    origin?.scroller?.classList.remove('dragging');
    origin = null;
  }
  reader.onpointercancel = () => {
    if (turn && !turn.finishing) finishTurn(false)
    endGesture()
  }
  reader.onpointerup = event => {
    if (!origin || origin.pointerId !== event.pointerId) return;
    const dx = event.clientX-origin.clientX;
    const dy = event.clientY-origin.clientY;
    const dragged = origin.dragging;
    endGesture();
    if (turn) {
      if (turn.finishing) return
      finishTurn(-turn.direction*dx > Math.min(80,turn.width*.21))
      return
    }
    if (dragged) return;
    if (Math.abs(dx)>35 && Math.abs(dx)>Math.abs(dy)*1.25) {
      navigate(dx<0?1:-1);
    } else if (Math.hypot(dx,dy)<9) {
      if (!question.hidden) navigate(1);
      else if (step === 1 && received === total && cursor < available) skip();
      else if (step === 0) navigate(1);
      else navigate(event.clientX-reader.getBoundingClientRect().left < reader.clientWidth/2 ? -1 : 1);
    }
  };
  document.addEventListener('keydown',event => {
    if (root.hidden) return;
    if (event.key === 'ArrowRight') navigate(1);
    if (event.key === 'ArrowLeft') navigate(-1);
  });

})()
