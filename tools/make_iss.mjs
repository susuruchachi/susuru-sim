// make_iss.py の続き: 頂点をまとめて、見た目が変わらない範囲で三角形を減らす
// 要: npm i @gltf-transform/core @gltf-transform/functions meshoptimizer
import { NodeIO } from '@gltf-transform/core';
import { weld, simplify, prune } from '@gltf-transform/functions';
import { MeshoptSimplifier } from 'meshoptimizer';
const io = new NodeIO();
const d = await io.read(process.argv[2]);
const count = () => d.getRoot().listMeshes().flatMap(m => m.listPrimitives()).reduce((s, p) => s + p.getIndices().getCount() / 3, 0);
const was = count();
await d.transform(weld(), simplify({ simplifier: MeshoptSimplifier, ratio: 0.3, error: 0.002 }), prune({ keepLeaves: true }));
console.log('三角形', was, '→', count());
await io.write(process.argv[3], d);
