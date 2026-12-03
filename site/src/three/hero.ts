import * as THREE from "three";

const ACCENT = 0x7ee787;
const BG = 0x0f1117;

type HeroHandle = { destroy: () => void };

/**
 * Sparse cell grid that "diffs" like a TUI renderer — phosphor green on dark.
 * Pauses off-screen and when prefers-reduced-motion is set.
 */
export function mountHero(container: HTMLElement): HeroHandle {
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  if (reduced) {
    container.style.background = `
      radial-gradient(ellipse 60% 50% at 70% 35%, rgba(126, 231, 135, 0.12), transparent 55%),
      linear-gradient(180deg, #12151c, ${cssHex(BG)})
    `;
    return { destroy: () => undefined };
  }

  const scene = new THREE.Scene();
  scene.fog = new THREE.Fog(BG, 18, 42);

  const camera = new THREE.PerspectiveCamera(42, 1, 0.1, 80);
  camera.position.set(0, 14, 18);
  camera.lookAt(0, 0, 0);

  const renderer = new THREE.WebGLRenderer({
    antialias: true,
    alpha: true,
    powerPreference: "low-power",
  });
  renderer.setClearColor(BG, 0);
  renderer.setPixelRatio(Math.min(window.devicePixelRatio, 1.75));
  container.appendChild(renderer.domElement);

  const cols = 28;
  const rows = 18;
  const count = cols * rows;
  const geo = new THREE.BoxGeometry(0.72, 0.08, 0.72);
  const mat = new THREE.MeshStandardMaterial({
    color: ACCENT,
    emissive: ACCENT,
    emissiveIntensity: 0.35,
    roughness: 0.55,
    metalness: 0.05,
  });
  const mesh = new THREE.InstancedMesh(geo, mat, count);
  mesh.instanceMatrix.setUsage(THREE.DynamicDrawUsage);
  scene.add(mesh);

  const light = new THREE.DirectionalLight(0xffffff, 0.55);
  light.position.set(6, 16, 8);
  scene.add(light);
  scene.add(new THREE.AmbientLight(0x6a7a88, 0.35));

  const pointerLight = new THREE.PointLight(ACCENT, 0, 16, 2);
  pointerLight.position.set(0, 6, 0);
  scene.add(pointerLight);

  const dummy = new THREE.Object3D();
  const seeds = new Float32Array(count);
  for (let i = 0; i < count; i++) seeds[i] = Math.random() * Math.PI * 2;

  let pointerX = 0;
  let pointerZ = 0;
  let targetIntensity = 0;
  let raf = 0;
  let running = true;
  let last = performance.now();

  const resize = () => {
    const { clientWidth: w, clientHeight: h } = container;
    if (w === 0 || h === 0) return;
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
    renderer.setSize(w, h, false);
  };

  const onPointer = (event: PointerEvent) => {
    const rect = container.getBoundingClientRect();
    const nx = ((event.clientX - rect.left) / rect.width) * 2 - 1;
    const ny = ((event.clientY - rect.top) / rect.height) * 2 - 1;
    pointerX = nx * (cols * 0.38);
    pointerZ = ny * (rows * 0.38);
    targetIntensity = 1.4;
  };

  const onLeave = () => {
    targetIntensity = 0;
  };

  const observer = new IntersectionObserver(
    ([entry]) => {
      running = entry?.isIntersecting ?? false;
      if (running && raf === 0) {
        last = performance.now();
        raf = requestAnimationFrame(tick);
      }
    },
    { threshold: 0.05 },
  );
  observer.observe(container);

  const tick = (now: number) => {
    raf = 0;
    if (!running) return;

    const dt = Math.min(0.05, (now - last) / 1000);
    last = now;
    const t = now * 0.001;

    camera.position.x = Math.sin(t * 0.12) * 1.4;
    camera.position.z = 18 + Math.cos(t * 0.1) * 0.8;
    camera.lookAt(0, 0, 0);

    pointerLight.position.x += (pointerX - pointerLight.position.x) * 0.08;
    pointerLight.position.z += (pointerZ - pointerLight.position.z) * 0.08;
    pointerLight.intensity += (targetIntensity - pointerLight.intensity) * 0.06;

    let i = 0;
    for (let z = 0; z < rows; z++) {
      for (let x = 0; x < cols; x++) {
        const wx = x - (cols - 1) / 2;
        const wz = z - (rows - 1) / 2;
        const wave =
          0.15 +
          0.55 * (0.5 + 0.5 * Math.sin(t * 1.6 + seeds[i]! + wx * 0.35 + wz * 0.28));
        const dx = wx - pointerLight.position.x;
        const dz = wz - pointerLight.position.z;
        const near = Math.exp(-(dx * dx + dz * dz) * 0.08) * pointerLight.intensity * 0.25;
        const h = wave + near;

        dummy.position.set(wx * 0.95, h * 0.55, wz * 0.95);
        dummy.scale.set(1, 1 + h * 2.2, 1);
        dummy.updateMatrix();
        mesh.setMatrixAt(i, dummy.matrix);
        i++;
      }
    }
    mesh.instanceMatrix.needsUpdate = true;
    mat.emissiveIntensity = 0.28 + pointerLight.intensity * 0.12 + Math.sin(t * 2) * 0.03;

    renderer.render(scene, camera);
    void dt;
    raf = requestAnimationFrame(tick);
  };

  window.addEventListener("resize", resize);
  container.addEventListener("pointermove", onPointer);
  container.addEventListener("pointerleave", onLeave);
  resize();
  raf = requestAnimationFrame(tick);

  return {
    destroy: () => {
      running = false;
      cancelAnimationFrame(raf);
      observer.disconnect();
      window.removeEventListener("resize", resize);
      container.removeEventListener("pointermove", onPointer);
      container.removeEventListener("pointerleave", onLeave);
      geo.dispose();
      mat.dispose();
      renderer.dispose();
      renderer.domElement.remove();
    },
  };
}

function cssHex(n: number): string {
  return `#${n.toString(16).padStart(6, "0")}`;
}
