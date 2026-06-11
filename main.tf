resource "tls_private_key" "rsa_key" {
  algorithm = "RSA"
  rsa_bits  = var.tls_key_bits
}

resource "aws_key_pair" "deployer_key" {
  key_name   = var.ssh_key_name
  public_key = tls_private_key.rsa_key.public_key_openssh
}

resource "local_file" "private_key" {
  content         = tls_private_key.rsa_key.private_key_pem
  filename        = var.ssh_key_filename
  file_permission = "0400"
}

data "aws_ami" "ubuntu_24_04" {
  most_recent = true
  owners      = var.ami_owner
  filter {
    name   = "name"
    values = var.ami_name_filter
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_instance" "app" {
  ami                    = data.aws_ami.ubuntu_24_04.id
  instance_type          = var.ec2_instance_type
  subnet_id              = var.subnet_id
  vpc_security_group_ids = var.vpc_security_group_ids
  key_name               = aws_key_pair.deployer_key.key_name

  tags = { Name = var.ec2_instance_name }

  provisioner "remote-exec" {
    inline = [
      "sudo apt-get update -y",
      "sudo apt-get install -y apache2",
      "sudo systemctl enable apache2",
      "sudo systemctl start apache2",
      <<-SCRIPT
      sudo tee /var/www/html/index.html > /dev/null << 'EOF'
      <!DOCTYPE html>
      <html lang="es">
      <head>
        <meta charset="UTF-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1.0"/>
        <title>Dungeon Explorer 3D</title>
        <style>
          * { margin: 0; padding: 0; box-sizing: border-box; }
          body { background: #000; overflow: hidden; font-family: 'Courier New', monospace; }
          canvas { display: block; }

          #ui {
            position: fixed; top: 0; left: 0; width: 100%; height: 100%;
            pointer-events: none; z-index: 10;
          }

          /* Crosshair */
          #crosshair {
            position: absolute; top: 50%; left: 50%;
            transform: translate(-50%, -50%);
            width: 24px; height: 24px;
          }
          #crosshair::before, #crosshair::after {
            content: ''; position: absolute; background: rgba(255,255,255,0.85);
            border-radius: 2px;
          }
          #crosshair::before { width: 2px; height: 100%; left: 50%; top: 0; transform: translateX(-50%); }
          #crosshair::after  { width: 100%; height: 2px; top: 50%; left: 0; transform: translateY(-50%); }

          /* HUD bars */
          #hud {
            position: absolute; bottom: 32px; left: 50%;
            transform: translateX(-50%);
            display: flex; gap: 24px; align-items: flex-end;
          }
          .bar-wrap { display: flex; flex-direction: column; align-items: center; gap: 6px; }
          .bar-label { color: #aaa; font-size: 11px; letter-spacing: 2px; text-transform: uppercase; }
          .bar {
            width: 140px; height: 10px; background: rgba(255,255,255,0.1);
            border-radius: 5px; overflow: hidden;
            border: 1px solid rgba(255,255,255,0.15);
          }
          .bar-fill { height: 100%; border-radius: 5px; transition: width 0.3s ease; }
          #hp-fill   { background: linear-gradient(90deg, #c0392b, #e74c3c); width: 100%; }
          #sta-fill  { background: linear-gradient(90deg, #1a7a4a, #27ae60); width: 100%; }
          /* Minimap */
          #minimap {
            position: absolute; top: 20px; left: 20px;
            width: 110px; height: 110px;
            background: rgba(0,0,0,0.55);
            border: 1px solid rgba(255,255,255,0.12);
            border-radius: 6px; overflow: hidden;
          }
          #minimapCanvas { width: 100%; height: 100%; }

          /* Overlay screens */
          .overlay {
            position: absolute; inset: 0;
            display: flex; flex-direction: column;
            align-items: center; justify-content: center;
            background: rgba(0,0,0,0.82);
            pointer-events: all;
          }
          .overlay h1 {
            font-size: clamp(28px, 5vw, 52px);
            color: #e0c97a; letter-spacing: 6px;
            text-transform: uppercase; margin-bottom: 8px;
          }
          .overlay p { color: #888; font-size: 14px; letter-spacing: 2px; margin-bottom: 32px; }
          .overlay button {
            padding: 14px 40px; font-size: 14px; letter-spacing: 3px;
            background: transparent; color: #e0c97a;
            border: 1px solid #e0c97a; cursor: pointer;
            text-transform: uppercase; transition: all 0.2s;
            font-family: 'Courier New', monospace;
            pointer-events: all;
          }
          .overlay button:hover { background: #e0c97a; color: #000; }
          .overlay .controls {
            margin-top: 28px; color: #555; font-size: 12px;
            letter-spacing: 2px; line-height: 2;
            text-align: center;
          }

          #dmg-flash {
            position: absolute; inset: 0;
            background: rgba(200,0,0,0);
            pointer-events: none;
            transition: background 0.08s;
          }
          #collect-flash {
            position: absolute; inset: 0;
            background: rgba(230,200,60,0);
            pointer-events: none;
            transition: background 0.1s;
          }
          .hidden { display: none !important; }
        </style>
      </head>
      <body>

      <div id="ui">
        <div id="crosshair"></div>

        <div id="minimap"><canvas id="minimapCanvas" width="110" height="110"></canvas></div>

        <div id="hud">
          <div class="bar-wrap">
            <div class="bar"><div class="bar-fill" id="hp-fill"></div></div>
            <div class="bar-label">Vida</div>
          </div>
          <div class="bar-wrap">
            <div class="bar"><div class="bar-fill" id="sta-fill"></div></div>
            <div class="bar-label">Stamina</div>
          </div>
        </div>

        <div id="dmg-flash"></div>
        <div id="collect-flash"></div>

        <div class="overlay" id="startScreen">
          <h1>Dungeon Explorer</h1>
          <p>Recoge todas las gemas y sobrevive</p>
          <button id="startBtn">Iniciar Juego</button>
          <div class="controls">
            WASD — Moverse &nbsp;|&nbsp; RATÓN — Mirar<br>
            SHIFT — Correr &nbsp;|&nbsp; Recoge gemas brillantes
          </div>
        </div>

        <div class="overlay hidden" id="gameOverScreen">
          <h1>Juego Terminado</h1>
          <p id="goMsg">Has sido derrotado</p>
          <button id="restartBtn">Reintentar</button>
        </div>
      </div>

      <script src="https://cdnjs.cloudflare.com/ajax/libs/three.js/r128/three.min.js"></script>
      <script>
      /* ─── CONFIG ─── */
      const MAZE_W = 15, MAZE_H = 15, CELL = 4;
      const PLAYER_SPEED = 6, SPRINT_MULT = 1.7;
      const ENEMY_SPEED = 2.8, ENEMY_DMG = 12, ENEMY_RANGE = 1.5;
      const NUM_GEMS = 12, NUM_ENEMIES = 6;
      const HP_MAX = 100, STA_MAX = 100;

      /* ─── STATE ─── */
      let hp = HP_MAX, sta = STA_MAX;
      let gemsCollected = 0;
      let running = false, gameOver = false;

      /* ─── SCENE SETUP ─── */
      const renderer = new THREE.WebGLRenderer({ antialias: true });
      renderer.setSize(window.innerWidth, window.innerHeight);
      renderer.shadowMap.enabled = true;
      renderer.shadowMap.type = THREE.PCFSoftShadowMap;
      renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
      document.body.appendChild(renderer.domElement);

      const scene = new THREE.Scene();
      scene.background = new THREE.Color(0x0a0508);
      scene.fog = new THREE.Fog(0x0a0508, 8, 28);

      const camera = new THREE.PerspectiveCamera(75, innerWidth / innerHeight, 0.1, 60);
      camera.position.set(CELL * 1.5, 1.65, CELL * 1.5);

      /* ─── LIGHTS ─── */
      const ambient = new THREE.AmbientLight(0x160d1a, 1.4);
      scene.add(ambient);

      function makeTorch(x, z) {
        const light = new THREE.PointLight(0xff6a20, 2.8, 10);
        light.position.set(x, 2.8, z);
        light.castShadow = true;
        scene.add(light);
        // flame mesh
        const flame = new THREE.Mesh(
          new THREE.SphereGeometry(0.12, 6, 6),
          new THREE.MeshStandardMaterial({ color: 0xff8c00, emissive: 0xff4400, emissiveIntensity: 3 })
        );
        flame.position.copy(light.position);
        scene.add(flame);
        return { light, flame };
      }

      /* ─── MATERIALS ─── */
      const wallMat = new THREE.MeshStandardMaterial({ color: 0x2a1f2d, roughness: 0.9, metalness: 0.1 });
      const floorMat = new THREE.MeshStandardMaterial({ color: 0x1a1220, roughness: 1 });
      const ceilMat  = new THREE.MeshStandardMaterial({ color: 0x110c14, roughness: 1 });
      const gemMats  = [0x3be8ff, 0xff3bea, 0x3bff7c, 0xffc93b].map(c =>
        new THREE.MeshStandardMaterial({ color: c, emissive: c, emissiveIntensity: 1.6, roughness: 0.1, metalness: 0.8 })
      );
      const enemyMat = new THREE.MeshStandardMaterial({ color: 0x8b0000, roughness: 0.7, emissive: 0x3b0000, emissiveIntensity: 0.6 });

      /* ─── MAZE GENERATION (recursive backtrack) ─── */
      function generateMaze(w, h) {
        const grid = Array.from({ length: h }, () => Array(w).fill(1));
        function carve(cx, cy) {
          const dirs = [[0,-2],[0,2],[-2,0],[2,0]].sort(() => Math.random() - 0.5);
          for (const [dx, dy] of dirs) {
            const nx = cx + dx, ny = cy + dy;
            if (nx > 0 && nx < w - 1 && ny > 0 && ny < h - 1 && grid[ny][nx] === 1) {
              grid[cy + dy / 2][cx + dx / 2] = 0;
              grid[ny][nx] = 0;
              carve(nx, ny);
            }
          }
        }
        grid[1][1] = 0;
        carve(1, 1);
        return grid;
      }

      const maze = generateMaze(MAZE_W, MAZE_H);
      const walls = [];

      /* ─── BUILD WORLD ─── */
      const wallGeo  = new THREE.BoxGeometry(CELL, CELL, CELL);
      const floorGeo = new THREE.PlaneGeometry(CELL, CELL);
      const ceilGeo  = new THREE.PlaneGeometry(CELL, CELL);

      const torches = [];
      let torchTick = 0;

      for (let row = 0; row < MAZE_H; row++) {
        for (let col = 0; col < MAZE_W; col++) {
          const x = col * CELL + CELL / 2;
          const z = row * CELL + CELL / 2;

          if (maze[row][col] === 1) {
            const m = new THREE.Mesh(wallGeo, wallMat);
            m.position.set(x, CELL / 2, z);
            m.castShadow = m.receiveShadow = true;
            scene.add(m);
            walls.push(m);

            // occasional torch on wall
            if (Math.random() < 0.08) torches.push(makeTorch(x, z));
          } else {
            const fl = new THREE.Mesh(floorGeo, floorMat);
            fl.rotation.x = -Math.PI / 2;
            fl.position.set(x, 0, z);
            fl.receiveShadow = true;
            scene.add(fl);

            const cl = new THREE.Mesh(ceilGeo, ceilMat);
            cl.rotation.x = Math.PI / 2;
            cl.position.set(x, CELL, z);
            scene.add(cl);
          }
        }
      }

      /* ─── GEMS ─── */
      const gemGeo = new THREE.OctahedronGeometry(0.28, 0);
      const gems = [];

      function randomFloorCell() {
        let col, row;
        do {
          col = Math.floor(Math.random() * (MAZE_W - 2)) + 1;
          row = Math.floor(Math.random() * (MAZE_H - 2)) + 1;
        } while (maze[row][col] !== 0 || (col === 1 && row === 1));
        return { x: col * CELL + CELL / 2, z: row * CELL + CELL / 2 };
      }

      for (let i = 0; i < NUM_GEMS; i++) {
        const { x, z } = randomFloorCell();
        const mat = gemMats[i % gemMats.length];
        const gem = new THREE.Mesh(gemGeo, mat);
        gem.position.set(x, 0.7, z);
        gem.castShadow = true;
        scene.add(gem);
        gems.push({ mesh: gem, collected: false });

        // glow point light
        const gl = new THREE.PointLight(mat.color, 1.2, 3.5);
        gl.position.copy(gem.position);
        scene.add(gl);
        gem.userData.glow = gl;
      }

      /* ─── ENEMIES ─── */
      const enemyGeo = new THREE.CapsuleGeometry
        ? new THREE.CapsuleGeometry(0.38, 0.8, 4, 8)
        : new THREE.CylinderGeometry(0.38, 0.38, 1.2, 8);
      const enemies = [];

      for (let i = 0; i < NUM_ENEMIES; i++) {
        const { x, z } = randomFloorCell();
        const mesh = new THREE.Mesh(enemyGeo, enemyMat.clone());
        mesh.position.set(x, 0.6, z);
        mesh.castShadow = true;
        scene.add(mesh);

        // eyes
        const eyeGeo = new THREE.SphereGeometry(0.07, 6, 6);
        const eyeMat = new THREE.MeshStandardMaterial({ color: 0xff2200, emissive: 0xff2200, emissiveIntensity: 3 });
        [-0.13, 0.13].forEach(ex => {
          const eye = new THREE.Mesh(eyeGeo, eyeMat);
          eye.position.set(ex, 0.35, -0.32);
          mesh.add(eye);
        });

        enemies.push({ mesh, dir: new THREE.Vector3(Math.random() - 0.5, 0, Math.random() - 0.5).normalize(), dmgTimer: 0 });
      }

      /* ─── POINTER LOCK + INPUT ─── */
      const keys = {};
      document.addEventListener('keydown', e => { keys[e.code] = true; });
      document.addEventListener('keyup',   e => { keys[e.code] = false; });

      const euler = new THREE.Euler(0, 0, 0, 'YXZ');
      let pointerLocked = false;

      document.addEventListener('pointerlockchange', () => {
        pointerLocked = document.pointerLockElement === renderer.domElement;
      });
      document.addEventListener('mousemove', e => {
        if (!pointerLocked || gameOver) return;
        euler.y -= e.movementX * 0.0018;
        euler.x -= e.movementY * 0.0018;
        euler.x = Math.max(-Math.PI / 3, Math.min(Math.PI / 3, euler.x));
        camera.quaternion.setFromEuler(euler);
      });

      document.getElementById('startBtn').addEventListener('click', startGame);
      document.getElementById('restartBtn').addEventListener('click', startGame);

      function startGame() {
        hp = HP_MAX; sta = STA_MAX; gemsCollected = 0; gameOver = false;
        camera.position.set(CELL * 1.5, 1.65, CELL * 1.5);
        euler.set(0, 0, 0); camera.quaternion.setFromEuler(euler);
        gems.forEach(g => { g.collected = false; g.mesh.visible = true; g.mesh.userData.glow.visible = true; });
        document.getElementById('startScreen').classList.add('hidden');
        document.getElementById('gameOverScreen').classList.add('hidden');
        updateHUD();
        renderer.domElement.requestPointerLock();
        running = true;
        loop();
      }

      /* ─── COLLISION ─── */
      const PLAYER_R = 0.4;
      function resolveCollision(pos) {
        for (const w of walls) {
          const half = CELL / 2 + PLAYER_R;
          const dx = pos.x - w.position.x;
          const dz = pos.z - w.position.z;
          if (Math.abs(dx) < half && Math.abs(dz) < half) {
            if (Math.abs(dx) > Math.abs(dz)) pos.x = w.position.x + Math.sign(dx) * half;
            else pos.z = w.position.z + Math.sign(dz) * half;
          }
        }
      }

      /* ─── HUD ─── */
      function updateHUD() {
        document.getElementById('hp-fill').style.width  = (hp  / HP_MAX  * 100) + '%';
        document.getElementById('sta-fill').style.width = (sta / STA_MAX * 100) + '%';
      }

      function flashDmg() {
        const el = document.getElementById('dmg-flash');
        el.style.background = 'rgba(200,0,0,0.35)';
        setTimeout(() => el.style.background = 'rgba(200,0,0,0)', 180);
      }
      function flashCollect() {
        const el = document.getElementById('collect-flash');
        el.style.background = 'rgba(230,200,60,0.28)';
        setTimeout(() => el.style.background = 'rgba(230,200,60,0)', 220);
      }

      /* ─── MINIMAP ─── */
      const mmCanvas = document.getElementById('minimapCanvas');
      const mmCtx = mmCanvas.getContext('2d');
      const MM = 110;

      function drawMinimap() {
        mmCtx.clearRect(0, 0, MM, MM);
        const cw = MM / MAZE_W, ch = MM / MAZE_H;

        for (let r = 0; r < MAZE_H; r++) {
          for (let c = 0; c < MAZE_W; c++) {
            mmCtx.fillStyle = maze[r][c] === 1 ? '#2a1f2d' : '#3a2b40';
            mmCtx.fillRect(c * cw, r * ch, cw, ch);
          }
        }
        gems.forEach(g => {
          if (g.collected) return;
          const gx = (g.mesh.position.x / (MAZE_W * CELL)) * MM;
          const gz = (g.mesh.position.z / (MAZE_H * CELL)) * MM;
          mmCtx.beginPath(); mmCtx.arc(gx, gz, 2.5, 0, Math.PI * 2);
          mmCtx.fillStyle = '#3be8ff'; mmCtx.fill();
        });
        enemies.forEach(en => {
          const ex = (en.mesh.position.x / (MAZE_W * CELL)) * MM;
          const ez = (en.mesh.position.z / (MAZE_H * CELL)) * MM;
          mmCtx.beginPath(); mmCtx.arc(ex, ez, 2, 0, Math.PI * 2);
          mmCtx.fillStyle = '#e74c3c'; mmCtx.fill();
        });
        // player
        const px = (camera.position.x / (MAZE_W * CELL)) * MM;
        const pz = (camera.position.z / (MAZE_H * CELL)) * MM;
        mmCtx.beginPath(); mmCtx.arc(px, pz, 3.5, 0, Math.PI * 2);
        mmCtx.fillStyle = '#e0c97a'; mmCtx.fill();
      }

      /* ─── MAIN LOOP ─── */
      const clock = new THREE.Clock();
      const dir3 = new THREE.Vector3();
      const moveVec = new THREE.Vector3();
      const camDir = new THREE.Vector3();

      let animId;
      function loop() {
        if (!running) return;
        animId = requestAnimationFrame(loop);
        const dt = Math.min(clock.getDelta(), 0.05);

        /* ── Player movement ── */
        const sprinting = keys['ShiftLeft'] || keys['ShiftRight'];
        const speed = PLAYER_SPEED * (sprinting ? SPRINT_MULT : 1) * dt;

        if (sprinting && (keys['KeyW'] || keys['KeyS'] || keys['KeyA'] || keys['KeyD'])) {
          sta = Math.max(0, sta - 18 * dt);
        } else {
          sta = Math.min(STA_MAX, sta + 10 * dt);
        }

        moveVec.set(0, 0, 0);
        camera.getWorldDirection(camDir); camDir.y = 0; camDir.normalize();
        const right = new THREE.Vector3().crossVectors(camDir, new THREE.Vector3(0, 1, 0));

        if (keys['KeyW']) moveVec.addScaledVector(camDir,  speed);
        if (keys['KeyS']) moveVec.addScaledVector(camDir, -speed);
        if (keys['KeyA']) moveVec.addScaledVector(right,  -speed);
        if (keys['KeyD']) moveVec.addScaledVector(right,   speed);

        camera.position.add(moveVec);
        camera.position.y = 1.65; // keep height
        resolveCollision(camera.position);

        /* ── Gem collection ── */
        gems.forEach(g => {
          if (g.collected) return;
          if (camera.position.distanceTo(g.mesh.position) < 1.1) {
            g.collected = true;
            g.mesh.visible = false;
            g.mesh.userData.glow.visible = false;
            gemsCollected++;
            flashCollect();
            updateHUD();
            if (gemsCollected >= NUM_GEMS) endGame(true);
          }
        });

        /* ── Enemies ── */
        enemies.forEach(en => {
          en.dmgTimer = Math.max(0, en.dmgTimer - dt);
          const toPlayer = new THREE.Vector3().subVectors(camera.position, en.mesh.position);
          toPlayer.y = 0;
          const dist = toPlayer.length();

          if (dist < 14) {
            // chase
            const step = ENEMY_SPEED * dt;
            const move = toPlayer.clone().normalize().multiplyScalar(step);
            en.mesh.position.add(move);
            en.mesh.position.y = 0.6;
            resolveCollision(en.mesh.position);
            en.mesh.lookAt(camera.position.x, en.mesh.position.y, camera.position.z);
          } else {
            // patrol
            const step = ENEMY_SPEED * 0.5 * dt;
            en.mesh.position.addScaledVector(en.dir, step);
            en.mesh.position.y = 0.6;
            const prev = en.mesh.position.clone();
            resolveCollision(en.mesh.position);
            if (!en.mesh.position.equals(prev)) en.dir.set(Math.random()-0.5, 0, Math.random()-0.5).normalize();
          }

          if (dist < ENEMY_RANGE && en.dmgTimer <= 0) {
            hp = Math.max(0, hp - ENEMY_DMG);
            en.dmgTimer = 0.9;
            flashDmg();
            updateHUD();
            if (hp <= 0) endGame(false);
          }
        });

        /* ── Torch flicker ── */
        torchTick += dt;
        torches.forEach((t, i) => {
          t.light.intensity = 2.4 + Math.sin(torchTick * 7 + i * 2.3) * 0.5;
        });

        /* ── Gem rotate ── */
        gems.forEach((g, i) => {
          if (!g.collected) {
            g.mesh.rotation.y += dt * 1.2;
            g.mesh.position.y = 0.65 + Math.sin(clock.elapsedTime * 1.5 + i) * 0.1;
          }
        });

        drawMinimap();
        renderer.render(scene, camera);
      }

      function endGame(won) {
        running = false; gameOver = true;
        if (document.pointerLockElement) document.exitPointerLock();
        const screen = document.getElementById('gameOverScreen');
        document.getElementById('goMsg').textContent = won
          ? `¡Victoria! Recogiste todas las gemas.`
          : `Has sido derrotado.`;
        screen.querySelector('h1').textContent = won ? '¡Victoria!' : 'Juego Terminado';
        screen.classList.remove('hidden');
      }

      window.addEventListener('resize', () => {
        camera.aspect = innerWidth / innerHeight;
        camera.updateProjectionMatrix();
        renderer.setSize(innerWidth, innerHeight);
      });
      </script>
      </body>
      </html>
      EOF
      SCRIPT
    ]

    connection {
      type        = "ssh"
      user        = var.ssh_connect_user
      private_key = tls_private_key.rsa_key.private_key_pem
      host        = self.public_ip
    }
  }
}
