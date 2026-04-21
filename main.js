const canvas = document.getElementById('gpuCanvas');
const unsupportedMsg = document.getElementById('unsupported');

// --- Mouse Interaction State ---
let pressed = -1;
let mouseX = 0.0;
let mouseY = 0.0;

async function init() {
    // --- 1. WebGPU Initialization ---
    if (!navigator.gpu) {
        canvas.style.display = 'none';
        unsupportedMsg.style.display = 'block';
        return;
    }

    const adapter = await navigator.gpu.requestAdapter();
    const device = await adapter.requestDevice();
    const context = canvas.getContext('webgpu');
    const format = navigator.gpu.getPreferredCanvasFormat();

    context.configure({ device, format });

    // --- 2. Load Shaders ---
    const response = await fetch('shader2.wgsl');
    const shaderCode = await response.text();
    const shaderModule = device.createShaderModule({ code: shaderCode });

    // --- 3. Simulation Parameters & Buffers ---
    const MAX_PARTICLES = 15000;
    let numParticles = 15000; 
    const particleDataSize = 16 * MAX_PARTICLES; 
    const initialParticleData = new Float32Array(numParticles * 4);

    const uniformBufferSize = 32; 
    const uniformBuffer = device.createBuffer({
        size: uniformBufferSize,
        usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
    });
    
    const uniformData = new ArrayBuffer(32);
    const uniformSize = new Uint32Array(uniformData, 0, 1); 
    const uniformDt = new Float32Array(uniformData, 4, 1); 
    const uniformMousePos = new Float32Array(uniformData, 8, 2);
    const uniformPressed = new Int32Array(uniformData, 16, 1);

    uniformSize[0] = numParticles; 

    // --- Spatial Grid Buffer ---
    const GRID_SIZE = 20;
    // Each cell is 256 bytes (4 bytes count + 63 * 4 bytes indices)
    const gridBufferSize = GRID_SIZE * GRID_SIZE * 256; 
    const gridBuffer = device.createBuffer({
        size: gridBufferSize,
        usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST,
    });

    // --- Initialize Galaxy/Orbital Positions ---
    const cols = Math.ceil(Math.sqrt(numParticles));
    const spacing = 0.015; 
    const startX = -((cols - 1) * spacing) / 2.0;
    const startY = -((cols - 1) * spacing) / 2.0;

    for (let i = 0; i < numParticles; i++) {
        const row = Math.floor(i / cols);
        const col = i % cols;
        const jitterX = (Math.random() - 0.5) * 0.002;
        const jitterY = (Math.random() - 0.5) * 0.002;

        let posX = startX + (col * spacing) + jitterX; 
        let posY = startY + (row * spacing) + jitterY; 

        let dist = Math.sqrt(posX * posX + posY * posY);
        let velX = 0.0;
        let velY = 0.0;

        if (dist > 0.001) {
            let tangentX = -posY / dist;
            let tangentY = posX / dist;
            let orbitalSpeed = 0.08 * Math.sqrt(dist); 
            velX = tangentX * orbitalSpeed;
            velY = tangentY * orbitalSpeed;
        }

        initialParticleData[i * 4 + 0] = posX; 
        initialParticleData[i * 4 + 1] = posY; 
        initialParticleData[i * 4 + 2] = velX;   
        initialParticleData[i * 4 + 3] = velY;   
    }

    // --- Create Ping-Pong Buffers ---
    const particleBufferA = device.createBuffer({
        size: particleDataSize,
        usage: GPUBufferUsage.VERTEX | GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST,
    });
    device.queue.writeBuffer(particleBufferA, 0, initialParticleData);

    const particleBufferB = device.createBuffer({
        size: particleDataSize,
        usage: GPUBufferUsage.VERTEX | GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST,
    });
    device.queue.writeBuffer(particleBufferB, 0, initialParticleData);

    // --- 4. Explicit Compute Pipeline Setup ---
    // FIX: Manually define BindGroupLayout to ensure all 3 pipelines are compatible
    const computeBindGroupLayout = device.createBindGroupLayout({
        entries: [
            { binding: 0, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'read-only-storage' } },
            { binding: 1, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'uniform' } },
            { binding: 2, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'storage' } },
            { binding: 4, visibility: GPUShaderStage.COMPUTE, buffer: { type: 'storage' } }
        ]
    });

    const computePipelineLayout = device.createPipelineLayout({
        bindGroupLayouts: [computeBindGroupLayout]
    });

    const computePipeline = device.createComputePipeline({
        layout: computePipelineLayout,
        compute: { module: shaderModule, entryPoint: 'computeMain' }
    });
    
    const clearPipeline = device.createComputePipeline({
        layout: computePipelineLayout,
        compute: { module: shaderModule, entryPoint: 'clearGrid' }
    });
    
    const buildPipeline = device.createComputePipeline({
        layout: computePipelineLayout,
        compute: { module: shaderModule, entryPoint: 'buildGrid' }
    });

    const computeBindGroupA = device.createBindGroup({
        layout: computeBindGroupLayout,
        entries: [
            { binding: 0, resource: { buffer: particleBufferA } }, 
            { binding: 1, resource: { buffer: uniformBuffer } },   
            { binding: 2, resource: { buffer: particleBufferB } },
            { binding: 4, resource: { buffer: gridBuffer } }  
        ]
    });

    const computeBindGroupB = device.createBindGroup({
        layout: computeBindGroupLayout,
        entries: [
            { binding: 0, resource: { buffer: particleBufferB } }, 
            { binding: 1, resource: { buffer: uniformBuffer } },   
            { binding: 2, resource: { buffer: particleBufferA } },
            { binding: 4, resource: { buffer: gridBuffer } }  
        ]
    });

    // --- 5. Render Pipelines ---
    const renderPipeline = device.createRenderPipeline({
        layout: 'auto',
        vertex: {
            module: shaderModule,
            entryPoint: 'vertexMain',
            buffers: [{
                arrayStride: 16, 
                stepMode: 'instance',
                attributes: [
                    { shaderLocation: 0, offset: 0, format: 'float32x2' }, 
                    { shaderLocation: 1, offset: 8, format: 'float32x2' }  
                ]
            }]
        },
        fragment: {
            module: shaderModule,
            entryPoint: 'fragmentMain',
            targets: [{ 
                format, 
                blend: {
                    color: { srcFactor: 'src-alpha', dstFactor: 'one', operation: 'add' },
                    alpha: { srcFactor: 'one', dstFactor: 'one', operation: 'add' }
                }
            }]
        },
        primitive: { topology: 'triangle-list' }
    });

    const bgRenderPipeline = device.createRenderPipeline({
        layout: 'auto',
        vertex: { module: shaderModule, entryPoint: 'bgVertexMain' },
        fragment: { module: shaderModule, entryPoint: 'bgFragmentMain', targets: [{ format }] },
        primitive: { topology: 'triangle-list' }
    });

    const bgBindGroup = device.createBindGroup({
        layout: bgRenderPipeline.getBindGroupLayout(0),
        entries: [{ binding: 3, resource: { buffer: uniformBuffer } }]
    });

    // --- Mouse Listeners ---
    function updateMousePos(event) {
        const rect = canvas.getBoundingClientRect();
        mouseX = ((event.clientX - rect.left) / rect.width) * 2.0 - 1.0;
        mouseY = -(((event.clientY - rect.top) / rect.height) * 2.0 - 1.0);
    }
    canvas.addEventListener('contextmenu', (e) => e.preventDefault());
    canvas.addEventListener('mousedown', (e) => { pressed = e.button; updateMousePos(e); });
    canvas.addEventListener('mouseup', () => pressed = -1);
    canvas.addEventListener('mousemove', (e) => { if (pressed !== -1) updateMousePos(e); });
    canvas.addEventListener('mouseleave', () => pressed = -1);

    // --- 6. Render Loop ---
    let lastTime = performance.now();
    let totalSteps = 0; 

    function frame() {
        let currentTime = performance.now();
        let dt = Math.min((currentTime - lastTime) / 1000.0, 0.05);
        lastTime = currentTime;

        const commandEncoder = device.createCommandEncoder();
        const NUM_SUBSTEPS = 2; 

        uniformDt[0] = dt / NUM_SUBSTEPS; 
        uniformMousePos[0] = mouseX;
        uniformMousePos[1] = mouseY;
        uniformPressed[0] = pressed;
        device.queue.writeBuffer(uniformBuffer, 0, uniformData); 

        const computePass = commandEncoder.beginComputePass();
        const workgroupCount = Math.ceil(numParticles / 64);
        const gridWorkgroupCount = Math.ceil((GRID_SIZE * GRID_SIZE) / 64);

        for (let i = 0; i < NUM_SUBSTEPS; i++) {
            const isEven = totalSteps % 2 === 0;
            const currentComputeBindGroup = isEven ? computeBindGroupA : computeBindGroupB;
            
            computePass.setBindGroup(0, currentComputeBindGroup);

            computePass.setPipeline(clearPipeline);
            computePass.dispatchWorkgroups(gridWorkgroupCount);

            computePass.setPipeline(buildPipeline);
            computePass.dispatchWorkgroups(workgroupCount);

            computePass.setPipeline(computePipeline);
            computePass.dispatchWorkgroups(workgroupCount);
            
            totalSteps++;
        }
        computePass.end();

        const currentRenderBuffer = (totalSteps % 2 === 1) ? particleBufferB : particleBufferA;
        const textureView = context.getCurrentTexture().createView();
        const renderPass = commandEncoder.beginRenderPass({
            colorAttachments: [{
                view: textureView,
                clearValue: { r: 0.05, g: 0.05, b: 0.1, a: 1.0 },
                loadOp: 'clear',
                storeOp: 'store'
            }]
        });

        renderPass.setPipeline(bgRenderPipeline);
        renderPass.setBindGroup(0, bgBindGroup);
        renderPass.draw(3, 1, 0, 0);

        renderPass.setPipeline(renderPipeline); 
        renderPass.setVertexBuffer(0, currentRenderBuffer);
        renderPass.draw(6, numParticles, 0, 0); 
        
        renderPass.end();
        device.queue.submit([commandEncoder.finish()]);
        requestAnimationFrame(frame);
    }
    requestAnimationFrame(frame);
}

init();