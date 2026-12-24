# Cedana Helm Charts

Repository with a collection of helm charts officially maintained to deploy Cedana, on a
Kubernetes cluster.

## cedana-helm

Chart for installing the spoke (one per cluster, serving the cluster's Cedana API) and the cedana
daemon (the helper, on every node).

### Installation

```bash
helm install cedana oci://registry-1.docker.io/cedana/cedana-helm -n cedana-system --create-namespace \
  --set enrollment.token=$ENROLLMENT_TOKEN
```

`$ENROLLMENT_TOKEN` is the only value it needs, and comes from the Cedana UI ("Add a cluster
or machine"). The install's notes say how to open the cluster's own UI and what to check. To
install from this repo instead, clone it and give `./cedana-helm-charts/cedana-helm` as the chart.

What most installs add:

| | |
|---|---|
| `--set cluster.name=production` | the cluster's name in the UI |
| `--set checkpoint.dir=s3://bucket/dir` | storage every node reaches (`cedana://`, `s3://`, `csx://` or a shared filesystem's path), so a checkpoint restores on any node; by default each node keeps its own in `/tmp` |
| `--set plugins.gpu=none` | no GPU plugin, on a cluster without GPUs |
| `-f cedana-helm/values-k3s.yaml` | on K3s |

The token enrolls the cluster with Cedana Cloud, which is where the nodes get Cedana's images and
binaries from, and lets your organization reach the cluster from your hosted Cedana URL; add
`--set enrollment.remoteControl=false` to keep it reachable only from inside the cluster.
Checkpoint, restore, policies and the cluster's own UI and API work without Cedana Cloud being
reachable, unless checkpoints are in Cedana's own storage (`cedana://`): nodes write and read that
directly in Cedana's bucket, over HTTPS, with a link for each file that Cedana Cloud signs. A new
node also needs it, to pull Cedana's images.

### Airgapped clusters

A cluster that can't reach Cedana Cloud runs without an enrollment token, from images copied into
your own registry. Checkpoint, restore, policies and the local UI all work; your organization's
hosted URL and `cedana://` storage don't.

1. Write the values that name your copies:

   ```yaml
   # airgapped.yaml
   imageRegistry: ""
   imagePullSecrets: [{name: my-registry}]  # a pull secret in cedana-system
   helper: {image: {repository: registry.example.com/cedana/cedana-helper}}
   spoke: {image: {repository: registry.example.com/cedana/cedana-propagator}}
   ui: {image: {repository: registry.example.com/cedana/cedana-ui}}
   tools: {image: {repository: registry.example.com/alpine/k8s}}
   upgrades: {chart: oci://registry.example.com/cedana/cedana-helm}
   # The plugins image with the GPU plugin in it. Its tag is the one helper.image has in the chart's
   # values.yaml: a node's daemon and plugins must be of one release. Without GPUs, use
   # cedana-plugins and set plugins.gpu to none, or the nodes try to download the GPU plugin and
   # their setup fails.
   plugins: {image: {repository: registry.example.com/cedana/cedana-plugins-gpu, tag: <helper.image.tag>}}
   checkpoint: {dir: s3://bucket/checkpoints}  # or any storage of your own
   ```

2. On a machine with internet access, log in with an enrollment token (Cedana UI, "Add a cluster or machine"). One not
   used to enroll a cluster lasts 7 days; create another for the next upgrade.

   ```bash
   docker login cloud.cedana.ai -u cedana --password-stdin <<<"$ENROLLMENT_TOKEN"
   ```

3. Copy each image this lists into your registry, from `cloud.cedana.ai/cedana/<name>` at the same
   tag (`alpine/k8s` is on Docker Hub). Your agreement with Cedana must include `kubernetes` for
   `cedana-plugins`, `gpu` too for `cedana-plugins-gpu`, and `token-factory` for `cedana-switchyard`:
   the registry refuses them otherwise, and says which is missing.

   ```bash
   helm template cedana ./cedana-helm -n cedana-system -f airgapped.yaml | grep 'image:' | sort -u
   ```

4. Install with the same values:

   ```bash
   helm install cedana ./cedana-helm --create-namespace -n cedana-system -f airgapped.yaml
   ```

For billing, export the cluster's signed usage from the UI's Billing page and send it to
contact@cedana.ai.

### Token Factory

Token Factory serves the cluster's models through Switchyard, an OpenAI-compatible gateway, and
wakes and parks them by demand from checkpoints. The spoke runs it with `values-token-factory.yaml`,
which also installs the NVIDIA Dynamo platform the models run on. Your organization's agreement must
include it: without, the spoke starts no model. A model wakes on any GPU node, so
set `checkpoint.dir` to storage every node reaches.

```bash
helm install cedana ./cedana-helm -n cedana-system --create-namespace \
  -f cedana-helm/values-token-factory.yaml --set checkpoint.dir=s3://bucket/dir \
  --set enrollment.token=$ENROLLMENT_TOKEN
```

On k3s (started after the NVIDIA container toolkit is installed, with `--default-runtime nvidia`)
add `-f cedana-helm/values-k3s.yaml` and
`--set tokenFactory.switchyard.service.type=NodePort --set tokenFactory.switchyard.service.nodePort=30400`;
the gateway then listens on `http://<node IP>:30400`.

Behind a Hugging Face mirror or a private registry, set `tokenFactory.huggingface.endpoint` and
`tokenFactory.engines.sglang.image` / `tokenFactory.engines.vllm.image` (list the same images under
`tokenFactory.enginePrepull.images`), and `tokenFactory.loopImage` for improvement loop runners (an image
with the runner's requirements installed). `tokenFactory.huggingface.tokenSecret.name` (key
`tokenFactory.huggingface.tokenSecret.key`, default `token`) names an existing Secret whose hub token
the spoke uses for gated repos.

### Values

[`values.yaml`](cedana-helm/values.yaml) documents every value; `helm show values` prints it. By section:

| Section | What it sets |
|---|---|
| `imageRegistry`, `imagePullSecrets` | where Cedana's images are pulled from |
| `enrollment` | the enrollment token, and what the organization's people and Cedana Engineering may do here |
| `cluster` | the cluster's `name` and `id` |
| `checkpoint` | where checkpoints are kept (`dir`), streaming, compression, and what happens when a restore fails |
| `gpu` | checkpoint and restore of GPU workloads |
| `criu` | CRIU's options and its device plugins |
| `daemon` | the cedana daemon's socket, logs, metrics and profiling |
| `plugins` | a version for each of `criu`, `ociRuntime`, `gpu` and `streamer`, or one `image` with them |
| `aws` | the login for S3 storage |
| `host` | what is set up on each node: containerd, host packages, `/dev/shm` |
| `helper`, `spoke`, `ui`, `csx`, `tokenFactory.switchyard` | the workloads. Each has `image` (`repository`, `tag`, `digest`, `pullPolicy`), `podAnnotations`, `resources`, `nodeSelector`, `tolerations` and `affinity`, and its own settings |
| `tokenFactory` | Token Factory, off by default |
| `upgrades`, `tools` | upgrades from the UI, and the image they and `helm uninstall` run in |
| `dynamo`, `nvidiaDevicePlugin` | subcharts, off by default, with their own charts' values |

A value the chart doesn't have, or of the wrong type, fails the install with its path
(`values.schema.json`). Sizes are Kubernetes quantities, such as `512Mi` or `8Gi`.

#### Values from an earlier chart

The sections above replace `config`, `hostConfig`, `daemonHelper` and `controllerManager`. Given an
earlier chart's values, the chart fails and names where each one went; none is ignored
([`moved-values.yaml`](cedana-helm/moved-values.yaml) lists them). `helm get values cedana -n
cedana-system` shows what an installed release was given: write those under their new names and
upgrade with them, without `--reuse-values`.

#### CRIU Device Plugins

The CRIU `nvidia-dev` and `infiniband` plugins are installed on every node by default.
They let CRIU checkpoint processes holding open `/dev/nvidia*` (e.g. NVML users) or
`/dev/infiniband/*` fds, and are inert on nodes without those devices. They follow
`plugins.criu`. To opt out (the plugin is removed from the node):

```bash
--set criu.plugins.nvidiaDev=false
--set criu.plugins.infiniband=false
```

#### Restricting Cedana to Specific Nodes

By default the Cedana helper runs on every node in the cluster. To limit it to a
specific set of nodes, label those nodes and set a matching `nodeSelector`:

- Label the nodes you want Cedana to run on:
```bash
kubectl label nodes <node-name> cedana.ai/enabled=true
```

- Set the selector at install time (or in a values override):
```bash
helm install cedana ./cedana-helm -n cedana-system --create-namespace \
  --set enrollment.token=$ENROLLMENT_TOKEN \
  --set-string helper.nodeSelector."cedana\.ai/enabled"=true
```

#### EKS Pod Identity for S3 checkpoints

The helper DaemonSet uses a dedicated `cedana-helper` ServiceAccount. The chart does not install the EKS Pod Identity Agent, create IAM roles or policies, or create Pod Identity associations.

1. Install the EKS Pod Identity Agent add-on on the cluster.
2. Create an IAM role with a least-privilege policy for the checkpoint bucket. Typical permissions are `s3:ListBucket` on the bucket and `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, `s3:AbortMultipartUpload`, and multipart-list permissions on the checkpoint prefix.
3. Associate that role with the chart namespace and the `cedana-helper` ServiceAccount.
4. Install or upgrade with:

```yaml
checkpoint:
  dir: s3://my-checkpoint-bucket/cedana
aws:
  credentialsMode: eksPodIdentity
  region: us-east-1
```

To use an externally managed ServiceAccount, set `helper.serviceAccount.create: false` and its `name`. Use `aws.credentialsMode: ambient` for IRSA, node roles, or other AWS default-chain credential sources. Static mode is the default and reads `aws.accessKeyId` and `aws.secretAccessKey` (or `aws.existingSecret`).

#### Spoke

Each cluster runs one spoke. The helper on every node holds a gRPC stream open to it (port 8091),
and installs the node's plugins from the registry the spoke serves: a new or upgraded helper waits up
to five minutes for the spoke to answer before it sets the node up, then goes on with the plugins the
node has. The spoke serves the cluster's API over HTTPS (8090) and gRPC (8091), with a certificate of its own CA (the `cedana-spoke-ca` ConfigMap), on the `cedana-spoke` Service.
Its state (its database and keys, and the binaries it keeps for the nodes) is on a
PersistentVolumeClaim (`spoke.persistence`, 4Gi); set `spoke.persistence.enabled=false` to keep it in
an emptyDir, lost with the pod, instead. The nodes' logs and traces
never leave the cluster: the spoke keeps them on the same volume for 30 days, within
`spoke.telemetry.maxSize` (2Gi), the oldest hours deleted first.

Callers present a Kubernetes token, and RBAC on the API group `cedana.ai` decides what they may
do (`spoke.auth=none` turns the checks off). The chart installs these ClusterRoles:

- `cedana-viewer`: read clusters, nodes, workloads, checkpoints, operations, policies, usage, logs and releases, and Token Factory's models, contracts, consumers, providers, rollouts and trainers. Part of the built-in `view` role.
- `cedana-editor`: the above, plus checkpoint, restore, deprecate and delete checkpoints, cancel operations, manage policies, manage Token Factory's models, contracts, consumers, rollouts and trainers, and chat with models. Part of `edit`.
- `cedana-admin`: everything, including upgrading Cedana and Token Factory's providers, consumers' keys and captured calls. Part of `admin`.
- `cedana-node`: lets the helper connect to the spoke; bound to the helper's ServiceAccount.

People who reach the cluster from your hosted Cedana URL act in it as the user `cedana:<email>` in the
group `cedana:admins`. An access key made there acts as its person, or as the user `cedana:key:<name>`,
in the group of its role: `cedana:admins`, `cedana:editors` or `cedana:viewers`. `enrollment.hostedRole`
is the role the chart gives people, and the most it gives a key, in every
namespace: `admin` (the default), `editor`, `viewer` or `none`. Change it with `helm upgrade`. With
`none`, bind the groups, or single people and keys, yourself:

```bash
# everyone in the organization may look
kubectl create clusterrolebinding hosted-viewers --clusterrole=cedana-viewer --group=cedana:admins
# one person may also checkpoint and restore, in one namespace
kubectl -n research create rolebinding ada --clusterrole=cedana-editor --user=cedana:ada@example.com
```

RBAC only adds: a binding of your own takes nothing away from what `hostedRole` gives everyone. To
check what someone may do, ask the API server as the spoke does. `kubectl auth can-i` answers wrongly,
as most of these resources are only names, not objects in the cluster:

```bash
kubectl create -o jsonpath='{.status.allowed}{"\n"}' -f - <<EOF
apiVersion: authorization.k8s.io/v1
kind: SubjectAccessReview
spec:
  user: cedana:ada@example.com
  groups: ["cedana:admins"]
  resourceAttributes: {group: cedana.ai, resource: checkpoints, verb: create, namespace: research}
EOF
```

The chart also binds `cedana-viewer` to the group `cedana:support`: Cedana Engineering, with a
short-lived support token Cedana Cloud issues for your organization, can read (never change) the
cluster through its gateway while `enrollment.remoteControl` is on (the default). Set
`enrollment.support=false` to leave the binding out.

#### Releases and upgrades

The cluster runs one Cedana release. A chart version names all of it: the images of the helper, spoke, UI
and Switchyard, and the version of each plugin. So it is always upgraded whole.

An admin (`cedana-admin`) upgrades it from the UI, which says under the cluster's name when there is a
newer release, or through the API (`POST /v1/clusters/local/release:upgrade`). The spoke then starts a job
that runs `helm upgrade`, with the values this install has:

1. It waits for running checkpoints and restores to end. New checkpoints wait for the upgrade, except those
   of a node that is going away.
2. It checks the values against the new chart. When they don't fit, it stops with nothing changed.
3. It upgrades, and waits for every node that was up to be healthy on the new release. When no more nodes
   become healthy for 15 minutes, or 5 when a pod can't start, it rolls back.

Checkpoints outlive upgrades. A release restores what the releases before it wrote, whatever version of
Cedana's parts a workload was started with, as long as the format of each part of a checkpoint is one of
the last five. Formats change now and then, not with every release. The release's own are the chart's
annotation `cedana.ai/checkpoint-formats`. How many of the cluster's checkpoints a release can restore, and
how many it makes too old, is said where you upgrade:

- in the UI, before the upgrade, which asks for a yes if it loses checkpoints, and after it
- in the notes of `helm upgrade`, and before one with `helm upgrade --dry-run=server`, by what the spoke keeps
  in the ConfigMap `cedana-spoke-checkpoints`

All values stay but those that hold a part of Cedana at a version of its own: its images' `tag` and
`digest`, a `-test` repository, and the versions under `plugins` (`none` stays). `kubectl -n cedana-system
get configmap cedana-spoke-upgrade -o yaml` shows how it goes, as the UI does.

The job is cluster-admin, the rights installing this chart takes, as the ServiceAccount `cedana-upgrader`,
which only that job uses. Whoever may create pods in the release's namespace can run one as it, as they can
already run one as the helper, which is privileged on every node: give that namespace to nobody but the
cluster's administrators. With `--set upgrades.enabled=false` neither is there, and the UI shows the
command to run instead:

```bash
helm upgrade cedana oci://registry-1.docker.io/cedana/cedana-helm -n cedana-system \
  --version <version> --reset-then-reuse-values
```

`--reset-then-reuse-values` keeps your values and takes the new chart's defaults for the rest;
`--reuse-values` would keep the old chart's versions too. Values that name a version stay as well, such as an airgapped
install's `plugins.image.tag`: set them to the new release's, or leave them out, in the same command. Where Argo CD or Flux keeps the install, change the
chart's version in Git: the UI shows the lines. From your own registry, copy the new release's images there
first (the UI lists them), and the chart too, naming it with `upgrades.chart`.

#### Shared Memory (SHM) Configuration

For workloads that require large shared memory, you can optionally increase the `/dev/shm` size on all nodes:

```bash
# /dev/shm at 10Gi, or at another size
helm install cedana oci://registry-1.docker.io/cedana/cedana-helm -n cedana-system --create-namespace \
  --set enrollment.token=$ENROLLMENT_TOKEN --set host.shm.enabled=true --set host.shm.size=20Gi
```

### Usage

See https://docs.cedana.ai/get-started/using-the-cedana-platform for usage instructions with the Cedana Platform!

### Examples

You can find samples on the Cedana Platform or check out the [cedana-samples](https://github.com/cedana/cedana-samples) for example spec files.

### Security

If you want to use our tools, but have specific security requirements reach out and let us know
about it.

- Daemonset requires privilege escalation for daemon container, and it updates the host directly with
  required dependencies and our cedana-daemon application.
- The spoke requires access to all pods to be able to list, checkpoint and restore them.
- SHM configuration requires privileged access to modify host filesystem and mount points.

### Uninstallation

To uninstall completely, simply run:

```bash
helm uninstall cedana -n cedana-system
```

The uninstaller removes Cedana from the nodes and what the chart and the spoke created, the spoke's
volume and so the cluster's history included. It goes on for a few minutes after `helm uninstall` returns, on
every node: one that is down then keeps Cedana's files. Checkpoints stay in their storage. So do your own
resources and their definitions, `policies.cedana.ai` and, with Token Factory, `models.cedana.ai`,
`contracts.cedana.ai`, `consumers.cedana.ai`, `providers.cedana.ai`, `rollouts.cedana.ai` and
`trainers.cedana.ai`: `kubectl delete crd <name>` removes one with every resource of it. To install the
chart again under another name or in another namespace, which Helm refuses while `policies.cedana.ai` is the
earlier release's, add `--take-ownership` (Helm 3.17 or later). The namespace stays too; if you made it with `--create-namespace`, delete it with
`kubectl delete namespace cedana-system`.

An enrolled cluster also removes itself from Cedana Cloud first (a pre-delete hook runs
`spoke deregister`): Cedana lists it as removed, with its usage kept, and installing it again with
the same enrollment token enrolls it again. The hook gives up on Cedana Cloud after 10 seconds and
still succeeds; only a hook pod that cannot start within a minute (its image cannot be pulled)
fails the uninstall. `helm uninstall --no-hooks` then skips it, and the uninstaller too, which is
also a hook: Cedana stays on the nodes, and the cluster has to be removed from Settings in the Cedana
UI. If you keep the namespace, delete its Secret `cedana-registry-uninstall` too, which holds the
enrollment token: the uninstall that failed left it. A cluster that is gone without being uninstalled is removed
there too; installed again, it needs a new enrollment token.
