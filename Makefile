# Local entry points, independent of the release and CI recipes.
.DEFAULT_GOAL := fast
.PHONY: fast help test check ui

fast help test check ui:
	@python3 -B tools/dev/run.py $@
