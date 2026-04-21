/*struct Uniforms {
    numParticles : u32,
    dt : f32,
    mouseX : f32,
    mouseY: f32,
    pressed: i32,       // 1 = left click, 2 = right click, 0 = no click
    _pad1: f32,         // Padding to reach 32 bytes
    _pad2: f32,
    _pad3: f32,
};

@group(0) @binding(1) var<uniform> uniforms: Uniforms;

struct Particle {
    pos : vec2<f32>,
    vel : vec2<f32>,
};

// --- Split into Input and Output buffers ---
@group(0) @binding(0) var<storage, read> particlesIn : array<Particle>;
@group(0) @binding(2) var<storage, read_write> particlesOut : array<Particle>;

const gravity: vec2<f32> = vec2<f32>(0.0, -0.004);
const interactionRadius: f32 = 0.1;
const repulsionForce: f32 = 0.05; 
const damping: f32 = 1.0 - 0.05; 
const bounds: f32 = 0.95;
 

fn rand(seed: f32) -> f32 {
    return fract(sin(seed) * 43758.5453123);
}

// --- Compute Pipeline (Physics) ---
@compute @workgroup_size(64)
fn computeMain(@builtin(global_invocation_id) id: vec3<u32>) {
    let index = id.x;
    
    if (index >= uniforms.numParticles) { return; }
    
    var force = gravity;
    var p = particlesIn[index];

    if (uniforms.pressed != -1) {
        let mousePos = vec2<f32>(uniforms.mouseX, uniforms.mouseY);
        let direction = normalize(mousePos - p.pos);
        force = direction * length(gravity);

        if (uniforms.pressed == 2) {
            force *= -1.0;
        }
    }

    let radiusSq = interactionRadius * interactionRadius;

    for (var i = 0u; i < uniforms.numParticles; i++) {
        if (i == index) { continue; }
        
        let other = particlesIn[i];
        let diff = p.pos - other.pos;
        let distSq = dot(diff, diff);

        if (distSq < radiusSq) {
            var dist = sqrt(distSq);
            var dir : vec2<f32>;

            if (dist < 0.00001) {
                dist = 0.00001;
                if (index % 2u == 0u) {
                    dir = vec2<f32>(1.0, 0.0);
                } else {
                    dir = vec2<f32>(-1.0, 0.0);
                }
            } else {
                dir = diff / dist;
            }
            //push particles apart based on how much they overlap
            //p.pos += dir * (interactionRadius - dist) * 0.5; // Move current particle

            let overlap = interactionRadius - dist;
            force += dir * (overlap) * repulsionForce; 
        }
    }

    p.vel += force;
    p.vel *= damping;
    p.pos += p.vel * uniforms.dt * 10.0;

    // Anti-Sticky Walls
    if (p.pos.x < -bounds) { p.pos.x = -bounds; p.vel.x = abs(p.vel.x); }
    if (p.pos.x > bounds)  { p.pos.x = bounds;  p.vel.x = -abs(p.vel.x); }
    if (p.pos.y < -bounds) { p.pos.y = -bounds; p.vel.y = abs(p.vel.y); }
    if (p.pos.y > bounds)  { p.pos.y = bounds;  p.vel.y = -abs(p.vel.y); }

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

    if (dist > 1.0) {
        discard;
    }

    let softEdge = 1.0 - smoothstep(0.6, 1.0, dist);
    let finalAlpha = color.a * softEdge;

    return vec4<f32>(color.rgb, finalAlpha);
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
        vec2<f32>(-1.0, -1.0),
        vec2<f32>(3.0, -1.0),
        vec2<f32>(-1.0, 3.0)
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
    let glowColor = vec3<f32>(1.0, 1.0, 1.0) * glow*0.5;
    
    return vec4<f32>(baseColor + glowColor, 1.0);
}*/
