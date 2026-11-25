# Dockerised arm64 .deb build for arc — openenterprise fork.
#
# Self-contained on purpose: the upstream root Makefile is left untouched so
# the fork's patch stack stays clean to rebase onto upstream. Run from here:
#
#   make -C packaging deb            # build + extract into packaging/packages/
#   make -C packaging deb ARC_ITERATION=oe2
#
# Requires an arm64 docker host (jarvis); the build is native (no qemu).
ARC_VERSION   ?= 26.09.4
ARC_ITERATION ?= oe1
ARC_ARCH      ?= arm64
DEB_IMAGE     ?= arc-deb:$(ARC_VERSION)-$(ARC_ITERATION)
CONTEXT       := ..

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

.PHONY: deb
deb: deb-image deb-extract ## Build the arm64 .deb into packaging/packages/

.PHONY: deb-image
deb-image: ## Build the packaging image (compiles arc + assembles the .deb inside)
	docker build \
	  --build-arg ARC_VERSION=$(ARC_VERSION) \
	  --build-arg ARC_ITERATION=$(ARC_ITERATION) \
	  --build-arg ARC_ARCH=$(ARC_ARCH) \
	  -t $(DEB_IMAGE) \
	  -f Dockerfile $(CONTEXT)

.PHONY: deb-extract
deb-extract: ## Copy the built .deb out of the image into packaging/packages/
	DEB_IMAGE=$(DEB_IMAGE) ./extractdeb.sh $(DEB_IMAGE)

.PHONY: clean
clean: ## Remove extracted packages/
	rm -rf packages/
