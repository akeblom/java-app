.ONESHELL:
SHELL     := /bin/bash
REPO_URL  := https://github.com/akeblom/java-app.git
REVISION  := $(shell git rev-parse HEAD)
IMAGE_TAG := $(shell git rev-parse --short HEAD)

.PHONY: setup run logs status clean trigger-setup help

## setup       Apply registry, PVC, tasks and pipeline to the cluster
setup:
	kubectl apply -f tekton/local-registry.yaml
	kubectl apply -f tekton/source-pvc.yaml
	kubectl apply -f tekton/tasks/
	kubectl apply -f tekton/pipeline.yaml

## run         Start a PipelineRun for the current commit
run:
	kubectl create -f - <<EOF
	apiVersion: tekton.dev/v1
	kind: PipelineRun
	metadata:
	  generateName: java-build-push-
	  namespace: default
	spec:
	  pipelineRef:
	    name: java-build-push
	  params:
	    - name: image-tag
	      value: "$(IMAGE_TAG)"
	    - name: repo-url
	      value: "$(REPO_URL)"
	    - name: revision
	      value: "$(REVISION)"
	  taskRunSpecs:
	    - pipelineTaskName: build-image
	      podTemplate:
	        hostNetwork: true
	  workspaces:
	    - name: source
	      persistentVolumeClaim:
	        claimName: tekton-source-pvc
	EOF

## logs        Follow logs for the latest PipelineRun
logs:
	tkn pipelinerun logs -f --last

## status      Show status of all PipelineRuns
status:
	kubectl get pipelineruns

## trigger-setup  Apply GitHub webhook trigger resources
trigger-setup:
	kubectl apply -f tekton/triggers/github-trigger.yaml
	@echo ""
	@echo "Next: set your webhook secret"
	@echo "  kubectl create secret generic github-webhook-secret \\"
	@echo "    --from-literal=secret=\"<your-token>\" \\"
	@echo "    --dry-run=client -o yaml | kubectl apply -f -"
	@echo ""
	@echo "Then expose with ngrok:"
	NODE_PORT=$$(kubectl get svc el-github-listener -o jsonpath='{.spec.ports[0].nodePort}')
	NODE_IP=$$(minikube ip)
	echo "  ngrok http $$NODE_IP:$$NODE_PORT"

## clean       Delete all PipelineRuns from the cluster
clean:
	kubectl delete pipelineruns --all

## help        Show available commands
help:
	@grep -E '^## ' Makefile | column -t -s '  '
