struct Uniforms {
    numParticles : u32,
    dt : f32,
    mouseX : f32,
    mouseY: f32,
    pressed: i32,       
    _pad1: f32,         
    _pad2: f32,
    _pad3: f32,
};

@group(0) @binding(1) var<uniform> uniforms: Uniforms;

struct Particle {
    pos : vec2<f32>,
    vel : vec2<f32>,
};

@group(0) @binding(0) var<storage, read> particlesIn : array<Particle>;
@group(0) @binding(2) var<storage, read_write> particlesOut : array<Particle>;

// --- Physics Constants ---
const G: f32 = 0.00000002;           
const softening: f32 = 0.0005;     
const bounds: f32 = 0.95;
const mouseForce: f32 = 0.0005;    
const damping: f32 = 0.99;        
const physicalDiameter: f32 = 0.015;  
const collisionStiffness: f32 = 1.5;  

// --- Spatial Grid Structures ---
const GRID_SIZE: u32 = 20u;
const CELL_CAPACITY: u32 = 63u; 

struct Cell {
    count: atomic<u32>,
    indices: array<u32, 63>,
}

@group(0) @binding(4) var<storage, read_write> grid : array<Cell>;

// --- 1. Clear Grid ---
@compute @workgroup_size(64)
fn clearGrid(@builtin(global_invocation_id) id: vec3<u32>) {
    let index = id.x;
    if (index >= GRID_SIZE * GRID_SIZE) { return; }
    atomicStore(&grid[index].count, 0u);
}

// --- 2. Build Grid ---
@compute @workgroup_size(64)
fn buildGrid(@builtin(global_invocation_id) id: vec3<u32>) {
    let index = id.x;
    if (index >= uniforms.numParticles) { return; }
    
    let p = particlesIn[index];
    
    let normPos = (p.pos + vec2<f32>(1.0, 1.0)) * 0.5;
    let gridX = u32(clamp(normPos.x * f32(GRID_SIZE), 0.0, f32(GRID_SIZE - 1u)));
    let gridY = u32(clamp(normPos.y * f32(GRID_SIZE), 0.0, f32(GRID_SIZE - 1u)));
    let cellIndex = gridY * GRID_SIZE + gridX;

    let cellPos = atomicAdd(&grid[cellIndex].count, 1u);
    if (cellPos < CELL_CAPACITY) {
        grid[cellIndex].indices[cellPos] = index;
    }
}

// --- 3. Compute Physics ---
@compute @workgroup_size(64)
fn computeMain(@builtin(global_invocation_id) id: vec3<u32>) {
    let index = id.x;
    if (index >= uniforms.numParticles) { return; }
    
    var force = vec2<f32>(0.0, 0.0);
    var p = particlesIn[index];

    // Mouse Interaction
    if (uniforms.pressed != -1) {
        let mousePos = vec2<f32>(uniforms.mouseX, uniforms.mouseY);
        let diff = mousePos - p.pos;
        let dist = length(diff);
        
        if (dist > 0.001) {
            let direction = diff / dist;
            if (uniforms.pressed == 2) {
                force -= direction * mouseForce; 
            } else {
                force += direction * mouseForce; 
            }
        }
    }

    let diameterSq = physicalDiameter * physicalDiameter;

    let normPos = (p.pos + vec2<f32>(1.0, 1.0)) * 0.5;
    let gridX = i32(clamp(normPos.x * f32(GRID_SIZE), 0.0, f32(GRID_SIZE - 1u)));
    let gridY = i32(clamp(normPos.y * f32(GRID_SIZE), 0.0, f32(GRID_SIZE - 1u)));

    // Grid Search (Own cell + 8 neighbors)
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let cx = gridX + x;
            let cy = gridY + y;

            if (cx >= 0 && cx < i32(GRID_SIZE) && cy >= 0 && cy < i32(GRID_SIZE)) {
                let cellIndex = u32(cy) * GRID_SIZE + u32(cx);
                let count = min(atomicLoad(&grid[cellIndex].count), CELL_CAPACITY);

                for (var i = 0u; i < count; i++) {
                    let otherIndex = grid[cellIndex].indices[i];
                    if (otherIndex == index) { continue; }
                    
                    let other = particlesIn[otherIndex];
                    let diff = other.pos - p.pos; 
                    let distSq = dot(diff, diff);

                    // Localized Gravity
                    let distSqSoft = distSq + softening;
                    let invDist = inverseSqrt(distSqSoft);
                    force += diff * (G * invDist * invDist * invDist);

                    // Solid Collision
                    if (distSq < diameterSq) {
                        let dist = max(sqrt(distSq), 0.00001); 
                        let overlap = physicalDiameter - dist;
                        force -= (diff / dist) * overlap * collisionStiffness; 
                    }
                }
            }
        }
    }

    p.vel += force;
    p.vel *= damping;
    p.pos += p.vel * uniforms.dt * 10.0;

    if (p.pos.x < -bounds) { p.pos.x = -bounds; p.vel.x = abs(p.vel.x) * 0.5; }
    if (p.pos.x > bounds)  { p.pos.x = bounds;  p.vel.x = -abs(p.vel.x) * 0.5; }
    if (p.pos.y < -bounds) { p.pos.y = -bounds; p.vel.y = abs(p.vel.y) * 0.5; }
    if (p.pos.y > bounds)  { p.pos.y = bounds;  p.vel.y = -abs(p.vel.y) * 0.5; }

    particlesOut[index] = p;
}

// --- Render Pipeline (Visuals) ---
struct VertexOutput {
    @builtin(position) position : vec4<f32>,
    @location(0) color : vec4<f32>,
    @location(1) uv : vec2<f32>, 
};

@vertex
fn vertexMain(@location(0) particlePos: vec2<f32>, 
              @location(1) particleVel: vec2<f32>,
              @builtin(vertex_index) vertexIndex: u32) -> VertexOutput {
    
    var pos = array<vec2<f32>, 6>(
        vec2<f32>(-1.0, -1.0), vec2<f32>(1.0, -1.0), vec2<f32>(-1.0, 1.0),
        vec2<f32>(-1.0, 1.0), vec2<f32>(1.0, -1.0), vec2<f32>(1.0, 1.0)
    );

    let localPos = pos[vertexIndex]; 
    let size = 0.008; 
    let offset = localPos * size;
    
    var output: VertexOutput;
    output.position = vec4<f32>(particlePos + offset, 0.0, 1.0);
    
    let speed = length(particleVel) * 50.0;
    output.color = vec4<f32>(0.2 + speed, 0.6, 1.0, 0.8);
    output.uv = localPos;
    
    return output;
}

@fragment
fn fragmentMain(@location(0) color: vec4<f32>, @location(1) uv: vec2<f32>) -> @location(0) vec4<f32> {
    let dist = length(uv);
    if (dist > 1.0) { discard; }
    let softEdge = 1.0 - smoothstep(0.6, 1.0, dist);
    return vec4<f32>(color.rgb, color.a * softEdge);
}

// --- Background Pipeline Shaders ---
@group(0) @binding(3) var<uniform> bgUniforms: Uniforms;

struct BgVertexOutput {
    @builtin(position) position : vec4<f32>,
    @location(0) uv : vec2<f32>,
};

@vertex
fn bgVertexMain(@builtin(vertex_index) vertexIndex: u32) -> BgVertexOutput {
    var pos = array<vec2<f32>, 3>(
        vec2<f32>(-1.0, -1.0), vec2<f32>(3.0, -1.0), vec2<f32>(-1.0, 3.0)
    );
    
    var output: BgVertexOutput;
    let localPos = pos[vertexIndex];
    output.position = vec4<f32>(localPos, 0.0, 1.0);
    output.uv = localPos; 
    return output;
}

@fragment
fn bgFragmentMain(@location(0) uv: vec2<f32>) -> @location(0) vec4<f32> {
    let mousePos = vec2<f32>(bgUniforms.mouseX, bgUniforms.mouseY);
    let dist = distance(uv, mousePos);
    let glow = 1.0 - smoothstep(0.0, 1.5, dist);
    
    let baseColor = vec3<f32>(0.05, 0.05, 0.1);
    let glowColor = vec3<f32>(1.0, 1.0, 1.0) * glow * 0.5;
    
    return vec4<f32>(baseColor + glowColor, 1.0);
}