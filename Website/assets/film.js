(() => {
  const dialog = document.querySelector('#cinema')
  const video = dialog.querySelector('video')
  const end = dialog.querySelector('.after-film')
  function play() {
    end.hidden = true
    video.controls = true
    video.currentTime = 0
    video.play().catch(() => { video.controls = true })
  }
  for (const trigger of document.querySelectorAll('#watch-film, .screen')) {
    trigger.addEventListener('click', () => {
      dialog.showModal()
      play()
    })
  }
  video.addEventListener('ended', () => {
    video.controls = false
    end.hidden = false
    end.querySelector('a').focus({preventScroll:true})
  })
  dialog.querySelector('#replay').onclick = play
  dialog.querySelector('#close-film').onclick = () => dialog.close()
  dialog.addEventListener('click', e => { if (e.target === dialog) dialog.close() })
  dialog.addEventListener('close', () => video.pause())
})()
