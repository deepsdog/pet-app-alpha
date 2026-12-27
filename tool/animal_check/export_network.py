"""Writes MobileNetV3-Large (Keras Applications, ImageNet weights, Apache 2.0)
as a flat list of operations (ops.json) and uint8 weights (weights.bin), run by
supabase/functions/check-post-photo/vision.ts. Batch norms are folded into the
convolutions; every output channel has its own minimum and scale."""
import json

import numpy as np
import tensorflow as tf

model = tf.keras.applications.MobileNetV3Large(
    include_top=False, input_shape=(256, 256, 3), include_preprocessing=False)
layers, seen = [], set()


def inputs(layer):
    ts = layer.input if isinstance(layer.input, list) else [layer.input]
    return [t._keras_history.operation for t in ts]


def visit(layer):
    if layer.name in seen:
        return
    seen.add(layer.name)
    if type(layer).__name__ != "InputLayer":
        for i in inputs(layer):
            visit(i)
    layers.append(layer)


visit(model.output._keras_history.operation)
users = {}
for l in layers:
    if type(l).__name__ != "InputLayer":
        for i in inputs(l):
            users.setdefault(i.name, []).append(l)

blob = bytearray()


def put_floats(a):
    at = len(blob)
    blob.extend(a.astype("<f4").tobytes())
    return {"o": at, "n": int(a.size)}


def put_kernel(k, axis):
    k = k.astype("f4")
    other = tuple(i for i in range(4) if i != axis)
    lo = np.minimum(k.min(other), 0)
    scale = np.maximum((np.maximum(k.max(other), 0) - lo) / 255, 1e-12)
    shape = [1] * 4
    shape[axis] = -1
    q = np.clip(np.round((k - lo.reshape(shape)) / scale.reshape(shape)), 0, 255).astype("u1")
    at = len(blob)
    blob.extend(q.tobytes())
    blob.extend(b"\0" * (-len(blob) % 4))
    s = put_floats(lo)["o"]
    put_floats(scale)
    return {"o": at, "s": s, "shape": list(k.shape), "axis": axis}


ops, index, folded = [], {}, {}
for l in layers:
    kind = type(l).__name__
    if kind == "InputLayer":
        index[l.name] = 0
        continue
    if l.name in folded:
        index[l.name] = index[folded[l.name]]
        continue
    source = [index[i.name] for i in inputs(l)]
    if kind in ("Conv2D", "DepthwiseConv2D"):
        assert l.activation.__name__ == "linear" and tuple(l.dilation_rate) == (1, 1)
        axis = 3 if kind == "Conv2D" else 2
        k = l.get_weights()[0]
        n = k.shape[axis]
        bias = l.get_weights()[1] if l.use_bias else np.zeros(n)
        after = users[l.name]
        if len(after) == 1 and type(after[0]).__name__ == "BatchNormalization":
            bn = after[0]
            w = dict(zip([v.name for v in bn.weights], bn.get_weights()))
            r = w["gamma"] / np.sqrt(w["moving_variance"] + bn.epsilon)
            shape = [1] * 4
            shape[axis] = n
            k = k * r.reshape(shape)
            bias = w["beta"] + (bias - w["moving_mean"]) * r
            folded[bn.name] = l.name
        op = {"t": "conv" if axis == 3 else "dw", "s": l.strides[0], "p": l.padding,
              "k": put_kernel(k, axis), "b": put_floats(np.asarray(bias))}
    elif kind == "ReLU":
        op = {"t": "relu6" if l.max_value == 6 else "relu"}
    elif kind == "Activation":
        op = {"t": l.activation.__name__}
    elif kind == "ZeroPadding2D":
        op = {"t": "pad", "p": [list(x) for x in l.padding]}
    else:
        op = {"t": {"GlobalAveragePooling2D": "gap", "Add": "add", "Multiply": "mul"}[kind]}
        if kind in ("Add", "Multiply") and len(source) == 1:  # with a constant
            c = [a for a in l._inbound_nodes[0].arguments.args if not hasattr(a, "_keras_history")]
            op["c"] = float(np.array(c[0]))
    op["i"] = source
    ops.append(op)
    index[l.name] = len(ops)

json.dump(ops, open("ops.json", "w"), separators=(",", ":"))
open("weights.bin", "wb").write(blob)
print(len(ops), "operations,", len(blob), "bytes")
