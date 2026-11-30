# Analysis and Conclusions
 
Interpretation of the results recorded in [`results.md`](./results.md).
 
## 1. Transfer learning clearly dominates when data is scarce
 
With only 1020 training images for 102 classes, the CNN trained from scratch never exceeded **~38% Val Accuracy**, even after applying the most common regularisation techniques (aggressive data augmentation, weight_decay, BatchNorm). Introducing ResNet18 pretrained on ImageNet, with barely any change to the rest of the pipeline, raised the result to **~79%** (feature extraction).
 
This confirms that the bottleneck was not the architecture of the classifier itself, but the lack of basic visual knowledge (edges, textures, shapes) that a network learns naturally when trained on millions of images, knowledge that 1020 flower images are not enough to build from scratch.
 
## 2. Selective fine-tuning adds a substantial improvement, with controlled risk
 
Unfreezing only the last residual block (`layer4`) of ResNet18, combined with a low, differentiated learning rate for that layer (`1e-4` versus `1e-3` for the new layer), raised the result from ~79% to **~91%** on validation. There was no need to retrain the whole model or to enlarge the dataset.
 
The practical key: the first layers of a pretrained network capture generic patterns, useful for any vision task; only the last layers are worth adjusting to the specific domain (here, flower textures and shapes).
 
## 3. `weight_decay` gave no measurable improvement in transfer learning
 
It was tried in both transfer learning phases (feature extraction and fine-tuning) and in both the difference compared with not using it was minimal (<1 percentage point), within the margin of random variability observed between identical runs. This contrasts with its clear effect on the CNN from scratch, where it halved the gap between training and validation accuracy.
 
**Reasonable hypothesis (not confirmed in isolation):** with relatively few free parameters (52K in feature extraction) or with a mechanism already bounded by low learning rates and few epochs (8.4M in fine-tuning), the room for L2 regularisation to add further value is limited. The general lesson: regularisation techniques should be validated empirically in each specific configuration, not assumed by default just because they worked in another context.
 
## 4. Memorising the training set did not mean harmful overfitting
 
In fine-tuning, the model reached 100% training accuracy from epoch 8-10, but the validation accuracy **kept improving** over that same period, unlike the CNN, where that same pattern did coincide with the stagnation and later deterioration of validation.
 
Practical conclusion: the gap between Train Acc and Val Acc, on its own, is not a sufficient signal of problematic overfitting. What matters is whether the validation metric stops improving (or gets worse), not whether the model manages to memorise the training set perfectly.
 
## 5. Repeated validation slightly inflates the reported result
 
The best model reached 90.78% on the validation split, but only **87.87%** on the test split (never used to make any decision during development). That drop of ~3 points is consistent and expected: by using `val` repeatedly to compare configurations (with/without weight_decay, number of epochs, architecture), the model ends up slightly "fitted" to that particular set, even though it was never trained directly on it.
 
**87.87% is the figure that should be reported as the final, honest result of the project**, not the 90.78% on validation.
 
## 6. Overall accuracy does not tell the whole story (imbalanced dataset)
 
Two test metrics give different results because they measure different things:
 
- **Test Accuracy (87.87%, weighted by sample):** classes with more images in test weigh more in the result.
- **Mean per-class accuracy (89.51%, unweighted):** all 102 classes count the same, regardless of how many images they have.
In this project the result came out **the opposite of the usual**: the per-class average was *higher* than the overall accuracy. The cause identified: *petunia* is the class with the most images in test (238) and, at the same time, one of the worst classified (55.88% correct). Because it weighs a lot by volume, its low performance drags the overall accuracy down more strongly than the unweighted average.
 
**Practical implication:** if the aim were to improve the model, *petunia* would be priority number one: it combines low accuracy with a high impact on the overall result, more than any other class in the top of "difficult classes".
 
## 7. Model errors: systematic, not random
 
The list of the most frequent confusions does not show scattered noise but a clear pattern: *petunia* accounts for 3 of the 10 most common confusions of the model (mistaken for hibiscus, garden phlox and morning glory), adding up to 55 errors from that class alone. The rest of the top-10 confusions are occasional (7-10 cases each), suggesting pairs of species with a genuine visual resemblance rather than isolated failures.
 
A useful distinction made during the analysis: a class with few images in test (e.g. *sweet pea*, 36 images, 44.44% correct) may look very "difficult" in percentage terms, but each additional miss moves the figure several points at once, so its result is statistically less reliable than that of a high-volume class such as *petunia*.
 
## Limitations and reliability notes
 
- **`cat_to_name.json`** (mapping from numeric index to flower name) is a community file, not an official source from Oxford or `torchvision`. At least one inconsistency was detected (`"lotus lotus"`, a duplicated name), so the names should be treated as approximate; the numeric class index is the reliable reference.
- No random seed (`torch.manual_seed`) was fixed in the training runs, so variability was observed between identical runs (e.g. 36.37% vs 37.65% in two runs of the same CNN experiment). The reported numbers correspond to the specific documented runs, not to an average of several repetitions.
- The effect of `weight_decay` was evaluated combined with other techniques in the CNN (augmentation + BatchNorm at the same time), so its individual contribution in that phase cannot be fully isolated.
 

