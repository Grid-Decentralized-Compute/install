import{existsSync as M,readdirSync as _,readFileSync as y,statSync as $}from"node:fs";import{join as i}from"node:path";import{gpuMaker as E}from"@grid/shared";import{inWords as X}from"./config";const P=/^0x(0300|0380|1200)/,l=n=>{try{return y(n,"utf8").trim()}catch{return""}},A=n=>{try{return _(n).sort()}catch{return[]}};function V(n="/",t=e=>$(e).gid){const e={cards:[],leftOut:[]},o=W(n),r=i(n,"sys/bus/pci/devices");for(const d of A(r)){const s=h=>l(i(r,d,h));if(s("vendor")!=="0x1002"||!P.test(s("class")))continue;const a=s("uevent").match(/^PCI_SLOT_NAME=(.+)$/m)?.[1]??d,u=s("uevent").match(/^DRIVER=(.+)$/m)?.[1]??null,m=Number(s("device")),c=O(n,m,Number(s("revision"))),R=A(i(r,d,"drm")).find(h=>h.startsWith("renderD"))??"",D=o.get(R)??0,p=F(m,D),g=p?"it is built into the processor and has no memory of its own":x(n,m,D,u,R);if(g!==null){e.leftOut.push({pci:a,name:c,why:g,builtIn:p});continue}const v=[i(n,"dev/kfd"),i(n,"dev/dri",R)],w=Math.round(Number(s("mem_info_vram_total"))/2**30);e.cards.push({pci:a,name:c,vramGb:w,render:R,groups:[...new Set(v.map(t))]})}return e}function F(n,t){const e=[90002,90012,100103,100303,100305,100306,110003];return[1,9].includes(n>>12)||e.includes(t)||t>=110500&&t<110600}const j=n=>{const t=i(n,"sys/bus/pci/devices");return A(t).some(e=>l(i(t,e,"vendor"))==="0x10de"&&l(i(t,e,"class")).startsWith("0x03"))},f=n=>l(i(n,"proc/sys/kernel/osrelease")),b=n=>M(i(n,"sys/module/amdgpu/version")),T={"6.8":136,"7.0":28};function C(n){if(b(n))return null;const[,t,e,o]=f(n).match(/^(\d+)\.(\d+)\.\d+(?:-(\d{1,3})-(?:generic|lowlatency)$)?/)??[];return Number(t)>7||t==="7"&&e!=="0"?!0:o===void 0?null:Number(o)>=(T[`${t}.${e}`]??1/0)}function K(n){return C(n)!==null?null:b(n)?"this machine runs AMD's own driver package. Keep it up to date: the newer ones clear a card's memory between programs":`the version of this kernel (${f(n)||"unknown"}) does not tell whether it clears a card's memory between programs. Linux 7.1 and Ubuntu's current kernels do`}const I="Install the newest kernel and firmware (on Ubuntu 24.04: sudo apt-get install --install-recommends linux-generic-hwe-24.04 linux-firmware) and restart the machine";function x(n,t,e,o,r){return(e?e<9e4:t<29456)?"it is too old for AMD's compute software":o==="vfio-pci"?"it is set aside for a virtual machine (driver vfio-pci). Give it back to this system and restart the machine":o!=="amdgpu"||!r||!M(i(n,"dev/dri",r))?`its driver did not start. ${I}`:C(n)===!1?`the kernel of this machine (${f(n)}) does not clear the card's memory between programs. ${I}`:M(i(n,"dev/kfd"))?e?null:"this machine cannot compute on it in the slot it is in. Turn on Above 4G Decoding in the BIOS, put the card straight into the mainboard instead of on a riser, and restart the machine":"the kernel of this machine lacks the part that programs compute with on an AMD card (/dev/kfd). Start it with Ubuntu's own kernel"}function W(n){const t=i(n,"sys/class/kfd/kfd/topology/nodes"),e=new Map;for(const o of A(t)){const r=l(i(t,o,"properties")),d=s=>Number(r.match(new RegExp(`^${s} (\\d+)$`,"m"))?.[1]??0);d("gfx_target_version")>0&&e.set(`renderD${d("drm_render_minor")}`,d("gfx_target_version"))}return e}function O(n,t,e){const r=`${l(i(n,"usr/share/libdrm/amdgpu.ids"))}
${N}`.split(`
`).map(a=>a.match(/^([0-9a-f]{1,4}),\s*([0-9a-f]{1,2}),\s*(\S.*?)\s*$/i)).find(a=>a&&Number.parseInt(a[1],16)===t&&Number.parseInt(a[2],16)===e),d=(a,u)=>a.toString(16).toUpperCase().padStart(u,"0"),s=r?.[3].split(" / ")[0]??`AMD GPU ${d(t,4)}-${d(e,2)}`;return E(s)==="amd"?s:`AMD ${s}`}const N=`
7550,C0,AMD Radeon RX 9070 XT
7550,C2,AMD Radeon RX 9070 GRE
7550,C3,AMD Radeon RX 9070
7590,C0,AMD Radeon RX 9060 XT
7590,C1,AMD Radeon RX 9060 XT LP
7590,C7,AMD Radeon RX 9060
7590,CF,AMD Radeon RX 9050
7590,DF,AMD Radeon RX 9050 4GB
7551,C0,AMD Radeon AI Pro R9700
7551,C1,AMD Radeon AI Pro R9700S
7551,C8,AMD Radeon AI Pro R9600D
744C,C8,AMD Radeon RX 7900 XTX
744C,CC,AMD Radeon RX 7900 XT
744C,CE,AMD Radeon RX 7900 GRE
747E,C8,AMD Radeon RX 7800 XT
747E,FF,AMD Radeon RX 7700 XT
747E,DB,AMD Radeon RX 7700
7480,C0,AMD Radeon RX 7600 XT
7480,CF,AMD Radeon RX 7600
7448,00,AMD Radeon Pro W7900
744A,00,AMD Radeon Pro W7900 Dual Slot
744B,00,AMD Radeon Pro W7900D
7449,00,AMD Radeon Pro W7800 48GB
745E,CC,AMD Radeon Pro W7800
7470,00,AMD Radeon Pro W7700
7460,00,AMD Radeon Pro V710
7461,00,AMD Radeon Pro V710 MxGPU
73A5,C0,AMD Radeon RX 6950 XT
73AF,C0,AMD Radeon RX 6900 XT
73BF,C0,AMD Radeon RX 6900 XT
73BF,C1,AMD Radeon RX 6800 XT
73BF,C3,AMD Radeon RX 6800
73DF,C0,AMD Radeon RX 6750 XT
73DF,C1,AMD Radeon RX 6700 XT
73DF,C5,AMD Radeon RX 6700 XT
73DF,FF,AMD Radeon RX 6700
73EF,C1,AMD Radeon RX 6650 XT
73FF,C1,AMD Radeon RX 6600 XT
73FF,C7,AMD Radeon RX 6600
73A3,00,AMD Radeon Pro W6800
73A1,00,AMD Radeon Pro V620
75A3,00,AMD Instinct MI355X
75A0,00,AMD Instinct MI350X
75A8,00,AMD Instinct MI350P
74A5,00,AMD Instinct MI325X
74A1,00,AMD Instinct MI300X
74B5,00,AMD Instinct MI300X VF
74A0,00,AMD Instinct MI300A
7408,00,AMD Instinct MI250X
740C,01,AMD Instinct MI250X / MI250
740F,02,AMD Instinct MI210
738C,01,AMD Instinct MI100`;function q(n,t){const e=t.split(`
`).map(r=>r.trim().split(/\s/)[0]).filter(Boolean).sort(),o=n.map(r=>r.pci).sort();return e.join()===o.join()?null:`a container of this host sees ${X(e)||"no card"} instead of ${X(o)}`}const k="Build the one for AMD cards (docker build -t grid-rental-amd node/rental-image-amd) and set GRID_DOCKER_IMAGE=grid-rental-amd",S=127;function z(n,t,e){const{code:o,stderr:r="",message:d}=e,s=(r.trim()||d).split(`
`).map(c=>c.trim()),a=s.find(c=>c.startsWith("gpu-check: "))??s.find(c=>c.startsWith("docker: "))??s[0],u=a.replace(/^(gpu-check|docker): (Error response from daemon: )?/,""),{name:m}=n[0];return/gathering device information/.test(a)?`Docker cannot hand over the ${m} (${u}). Docker Desktop on Linux cannot reach an AMD card: install Docker Engine instead. If that is what you use, restart the machine, then start the node again`:o===S?`the image ${t} is not made for AMD cards. ${k}`:/unable to find image/i.test(r)&&!a.startsWith("gpu-check: ")?`the image ${t} is not on this machine. ${k}`:`the ${m} does not work in a container (${u}). AMD's compute software supports Radeon RX 7000 and RX 9000, Radeon PRO W7000, W6800 and V620, Radeon AI PRO R9000 and Instinct MI cards, but not the RX 7600 XT, PRO W7600 and PRO W7500. With a card it supports, restart the machine and start the node again. To offer this machine without the card, set GRID_GPU=none`}export{z as checkProblem,V as findAmd,j as hasNvidia,K as kernelNote,q as sawOther};
