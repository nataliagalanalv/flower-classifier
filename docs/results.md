# Project Results: Flower Classifier (Oxford 102 Flowers)
 
Complete record of all the experiments run, with their metrics. For the interpretation and conclusions, see [`analysis_results.md`](./analysis_results.md).
 
## Environment
 
- Python 3.14.7
- PyTorch 2.14.0 (build `+cu126`, CUDA 12.6)
- GPU: NVIDIA GeForce RTX 4060 Laptop
- Dataset: [Oxford 102 Flowers](https://www.robots.ox.ac.uk/~vgg/data/flowers/102/) (`torchvision.datasets.Flowers102`)
## Dataset
 
| Split | Number of images |
| --- | --- |
| train | 1020 |
| val | 1020 |
| test | 6149 |
 
102 classes, between 40 and 258 images per class in total (imbalanced dataset).
 
## Experiment 1: CNN from scratch (`SimpleCNN`)
 
Architecture: 4 convolutional blocks (32→64→128→256 filters, 3x3 kernel, BatchNorm, ReLU, MaxPool) + Dropout(0.5) + final linear layer. Input 128x128. Adam optimizer (`lr=0.001`).
 
| Configuration | Epochs | Max Val Acc | Final Train Acc | Train-Val gap |
| --- | --- | --- | --- | --- |
| Baseline (only `RandomHorizontalFlip`, no BatchNorm/weight_decay) | 20 | ~25.0% | 84.4% | ~61 pts |
| + advanced augmentation + weight_decay(1e-4) + BatchNorm | 20 | 33.1% | 62.2% | ~29 pts |
| + advanced augmentation + weight_decay(1e-4) + BatchNorm | 30 | 37.65% | 74.9%–75.0% | ~29-40 pts |
 
## Experiment 2: ResNet18 Feature Extraction
 
ResNet18 pretrained on ImageNet, whole backbone frozen, only the `fc` layer (102 classes) is trained. Input 224x224. Adam optimizer over `model.fc.parameters()`.
 
| Configuration | Epochs | Trainable parameters | Max Val Acc | Final Train Acc |
| --- | --- | --- | --- | --- |
| `lr=0.001`, no weight_decay | 20 | 52,326 (0.47%) | 79.22% | 98.24% |
| `lr=0.001`, weight_decay=1e-4 | 20 | 52,326 (0.47%) | 79.12% | 97.84% |
 
## Experiment 3: ResNet18 Fine-tuning (`layer4` + `fc`)
 
The `layer4` block is additionally unfrozen. Adam optimizer with two learning-rate groups: `layer4` at `1e-4`, `fc` at `1e-3`.
 
| Configuration | Epochs | Trainable parameters | Max Val Acc | Final Train Acc |
| --- | --- | --- | --- | --- |
| No weight_decay | 20 | 8,446,054 (~75%) | **90.78%** | 100% (from epoch 8) |
| weight_decay=1e-4 | 20 | 8,446,054 (~75%) | 90.00% | 100% (from epoch 10) |
 
**Final model selected:** fine-tuning without weight_decay (`best_resnet18_finetune.pth`), as it is the configuration with the highest Val Acc of the whole project.
 
## Final evaluation on the `test` split
 
Run only once, with the `best_resnet18_finetune.pth` model, with no later adjustments.
 
| Metric | Value |
| --- | --- |
| Test Loss | 0.5144 |
| **Test Accuracy** | **87.87%** |
| Mean per-class accuracy (unweighted, 102 classes) | 89.51% |
 
## Top 10 most frequent confusions (test set)
 
| True class | Predicted class | Times |
| --- | --- | --- |
| petunia (50) | hibiscus (82) | 25 |
| petunia (50) | garden phlox (31) | 19 |
| petunia (50) | morning glory (75) | 11 |
| primula (52) | wallflower (45) | 10 |
| camellia (95) | mallow (96) | 9 |
| sweet william (29) | garden phlox (31) | 8 |
| snapdragon (10) | trumpet creeper (100) | 7 |
| passion flower (76) | great masterwort (37) | 7 |
| lotus lotus (77)* | water lily (72) | 7 |
| cyclamen (87) | lotus lotus (77)* | 7 |
 
*\*Name exactly as it appears in the `cat_to_name.json` mapping file (an unofficial community source); possible inconsistency in that file, see the reliability note in `analysis_results.md`.*
 
## The 15 hardest classes (lowest accuracy on test)
 
| Class | Accuracy | Images in test |
| --- | --- | --- |
| sweet pea (3) | 44.44% | 36 |
| petunia (50) | 55.88% | 238 |
| canterbury bells (2) | 60.00% | 20 |
| canna lily (89) | 61.29% | 62 |
| sweet william (29) | 61.54% | 65 |
| primula (52) | 61.64% | 73 |
| camellia (95) | 61.97% | 71 |
| azalea (71) | 63.16% | 76 |
| hibiscus (82) | 65.77% | 111 |
| corn poppy (25) | 66.67% | 21 |
| columbine (83) | 66.67% | 66 |
| sword lily (42) | 67.27% | 110 |
| snapdragon (10) | 70.15% | 67 |
| clematis (81) | 73.91% | 92 |
| mexican petunia (97) | 79.03% | 62 |
 
## Final comparative summary
 
| Approach | Reported metric | Value |
| --- | --- | --- |
| CNN from scratch (best config., 30 epochs) | Val Acc | 37.65% |
| ResNet18 Feature Extraction | Val Acc | 79.22% |
| ResNet18 Fine-tuning | Val Acc | 90.78% |
| **ResNet18 Fine-tuning** | **Test Acc (final)** | **87.87%** |
 
Generated artifacts: `outputs/confusion_matrix.png` (full 102x102 confusion matrix), `.pth` checkpoints of all the experiments.
 