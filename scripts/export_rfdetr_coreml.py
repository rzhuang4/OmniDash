#!/usr/bin/env python3
"""Export RF-DETR Nano to Apple Neural Engine FP16 Core ML (.mlpackage).

Produces canonical I/O tensor names (`input`, `dets`, `labels`) and stores
`rfdetr_class_names` JSON inside `user_defined_metadata` for OmniDash's
`RFDETRCoreMLDetector`.

Supports `--dry-run` on Linux/Windows to verify contract metadata without macOS coremltools.
"""

import argparse
import json
import os
import shutil
import sys
from pathlib import Path

COCO_91_CLASS_NAMES = [
    "background", "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train",
    "truck", "boat", "traffic light", "fire hydrant", "street sign", "stop sign",
    "parking meter", "bench", "bird", "cat", "dog", "horse", "sheep", "cow", "elephant",
    "bear", "zebra", "giraffe", "hat", "backpack", "umbrella", "shoe", "eye glasses",
    "handbag", "tie", "suitcase", "frisbee", "skis", "snowboard", "sports ball", "kite",
    "baseball bat", "baseball glove", "skateboard", "surfboard", "tennis racket", "bottle",
    "plate", "wine glass", "cup", "fork", "knife", "spoon", "bowl", "banana", "apple",
    "sandwich", "orange", "broccoli", "carrot", "hot dog", "pizza", "donut", "cake",
    "chair", "couch", "potted plant", "bed", "mirror", "dining table", "window", "desk",
    "toilet", "door", "tv", "laptop", "mouse", "remote", "keyboard", "cell phone",
    "microwave", "oven", "toaster", "sink", "refrigerator", "blender", "book", "clock",
    "vase", "scissors", "teddy bear", "hair drier", "toothbrush",
]

CONTRACT = {
    "model": "RFDETRNano",
    "input_name": "input",
    "input_shape": [1, 3, 384, 384],
    "outputs": ["dets", "labels"],
    "precision": "float16",
    "coreml_neural_engine": True,
    "metadata_key": "rfdetr_class_names",
    "target_filename": "RFDETRNano_fp16_ane.mlpackage",
    "class_count": len(COCO_91_CLASS_NAMES),
}


def export_coreml(output_dir: Path, weights: str | None) -> Path:
    import coremltools as ct  # type: ignore
    from rfdetr import RFDETRNano  # type: ignore

    output_dir.mkdir(parents=True, exist_ok=True)
    work_dir = output_dir / "_export_tmp"
    if work_dir.exists():
        shutil.rmtree(work_dir)
    work_dir.mkdir(parents=True, exist_ok=True)

    print(f"[export] Loading RF-DETR Nano (weights={weights or 'pretrained COCO'})...")
    model = RFDETRNano(pretrain_weights=weights) if weights else RFDETRNano()
    exported = model.export(
        format="coreml",
        output_dir=str(work_dir),
        coreml_precision="float16",
        coreml_neural_engine=True,
    )

    # Locate produced .mlpackage
    exported_path = Path(exported) if exported and Path(exported).exists() else None
    if exported_path is None:
        candidates = sorted(work_dir.glob("*.mlpackage"))
        if not candidates:
            raise FileNotFoundError(f"No .mlpackage produced in {work_dir}")
        exported_path = candidates[0]

    print(f"[export] Normalizing I/O names and metadata on {exported_path}...")
    mlmodel = ct.models.MLModel(str(exported_path))
    spec = mlmodel.get_spec()

    old_input_name = spec.description.input[0].name
    if old_input_name != "input":
        ct.utils.rename_feature(spec, old_input_name, "input")

    # Identify dets (..., 4) and labels (..., C) outputs by tensor shape/position
    out_descs = list(spec.description.output)
    if len(out_descs) >= 2:
        dets_old = out_descs[0].name
        labels_old = out_descs[1].name
        for od in out_descs:
            shape = list(od.type.multiArrayType.shape)
            if shape and shape[-1] == 4:
                dets_old = od.name
            elif shape and shape[-1] >= 10:
                labels_old = od.name
        if dets_old != "dets":
            ct.utils.rename_feature(spec, dets_old, "dets")
        if labels_old != "labels":
            ct.utils.rename_feature(spec, labels_old, "labels")

    # Embed class labels metadata for dynamic Swift post-processor loading
    spec.description.metadata.userDefined["rfdetr_class_names"] = json.dumps(
        COCO_91_CLASS_NAMES, ensure_ascii=False
    )
    spec.description.metadata.shortDescription = (
        "RF-DETR Nano FP16 ANE model exported for OmniDash Road Vision (Apache 2.0)"
    )

    final_path = output_dir / CONTRACT["target_filename"]
    if final_path.exists():
        shutil.rmtree(final_path)
    normalized = ct.models.MLModel(spec, weights_dir=mlmodel.weights_dir)
    normalized.save(str(final_path))
    shutil.rmtree(work_dir, ignore_errors=True)
    print(f"[export] Saved canonical Core ML bundle -> {final_path}")
    return final_path


def main() -> int:
    parser = argparse.ArgumentParser(description="Export RF-DETR Nano to ANE FP16 Core ML")
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("Apps/OmniDashApp/Resources/Models"),
        help="Destination directory for RFDETRNano_fp16_ane.mlpackage",
    )
    parser.add_argument("--weights", type=str, default=None, help="Optional custom .pth checkpoint")
    parser.add_argument("--dry-run", action="store_true", help="Print export contract without running coremltools")
    args = parser.parse_args()

    if args.dry_run:
        print(json.dumps(CONTRACT, indent=2, ensure_ascii=False))
        return 0

    if sys.platform != "darwin":
        print(
            "[warn] Native Core ML export requires macOS (GitHub Actions macos-15 runner). Use --dry-run to validate contract.",
            file=sys.stderr,
        )
        return 1

    export_coreml(args.output_dir, args.weights)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
