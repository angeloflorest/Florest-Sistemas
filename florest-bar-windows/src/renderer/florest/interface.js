(()=>{
 const root=document.documentElement;
 const buttons=document.querySelectorAll('.tema-switch');
 function set(dark){
   root.dataset.theme=dark?'dark':'light';
   for(const btn of buttons){
     btn.setAttribute('aria-label',dark?'Usar tema claro':'Usar tema escuro');
     btn.title=btn.getAttribute('aria-label');
     btn.querySelector('path').setAttribute('d',dark?'M18 12a6 6 0 1 1-12 0 6 6 0 1 1 12 0M12 1v2m0 18v2M1 12h2m18 0h2M4 4l1 1m14 14 1 1M4 20l1-1M19 5l1-1':'M21 13A9 9 0 1 1 11 3a8 8 0 0 0 10 10Z');
   }
 }
 try{set(localStorage.getItem('florest-tema')==='dark')}catch{set(false)}
 for(const btn of buttons)btn.onclick=()=>{
   set(root.dataset.theme!=='dark');
   try{localStorage.setItem('florest-tema',root.dataset.theme)}catch{}
 };
})();
