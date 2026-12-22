process ALIGN_BAM {
    tag "${meta.id}"
    label 'process_high'

    conda "${moduleDir}/environment.yml"
    container "${workflow.containerEngine in ['singularity', 'apptainer'] && !task.ext.singularity_pull_docker_container
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/c3/c35079783373af6d41a5e19407198b8488a4cb08c74415b8c76a9b143dbf4856/data'
        : 'community.wave.seqera.io/library/bwa-mem3_fgumi:a471e8e04d2dc663'}"

    input:
    tuple val(meta), path(unmapped_bam)
    tuple val(meta2), path(fasta), path(fasta_fai), path(dict)
    tuple val(meta3), path(index)
    val sort_order

    output:
    tuple val(meta), path("*.mapped.bam"), emit: bam
    tuple val(meta), path("*.mapped.bam.bai"), emit: bai, optional: true
    tuple val("${task.process}"), val('bwamem3'), eval("bwa-mem3 version | sed -nE '1 s/^([0-9]+(\\.[0-9]+)+).*/\\1/p'"), emit: versions_bwamem3, topic: versions
    tuple val("${task.process}"), val('fgumi'), eval('fgumi --version | sed "s/^fgumi //"'), emit: versions_fgumi, topic: versions

    when:
    task.ext.when == null || task.ext.when

    script:
    def fastq_args = task.ext.fastq_args ?: ''
    def bwa_args = task.ext.bwa_args ?: ''
    def zipper_args = task.ext.zipper_args ?: ''
    def sort_args = task.ext.sort_args ?: ''
    def prefix = task.ext.prefix ?: "${meta.id}"
    if (!(sort_order in ['none', 'template-coordinate', 'coordinate'])) {
        error("ALIGN_BAM: unknown sort order '${sort_order}', use none, template-coordinate or coordinate")
    }
    def output = sort_order == 'none' ? "--output ${prefix}.mapped.bam" : ''
    def sort_command = sort_order == 'none'
        ? ''
        : """\\
        | fgumi \\
            sort \\
            --input /dev/stdin \\
            --output ${prefix}.mapped.bam \\
            --order ${sort_order} \\
            ${sort_order == 'coordinate' ? '--write-index' : ''} \\
            --threads ${task.cpus} \\
            ${sort_args}"""
    """
    INDEX=\$(find -L ./ -name '*.amb' ! -name '*.meth.amb' | sed 's/\\.amb\$//')
    test -n "\$INDEX"
    test "\$(printf '%s\\n' "\$INDEX" | wc -l)" -eq 1

    fgumi \\
        fastq \\
        --input ${unmapped_bam} \\
        ${fastq_args} \\
        | bwa-mem3 \\
            mem \\
            --bam=0 \\
            -p \\
            -t ${task.cpus} \\
            ${bwa_args} \\
            "\$INDEX" \\
            - \\
        | fgumi \\
            zipper \\
            --unmapped ${unmapped_bam} \\
            --reference ${fasta} \\
            ${output} \\
            ${zipper_args} ${sort_command}
    """

    stub:
    def prefix = task.ext.prefix ?: "${meta.id}"
    def bam_index = sort_order == 'coordinate' ? "touch ${prefix}.mapped.bam.bai" : ''
    """
    touch ${prefix}.mapped.bam
    ${bam_index}
    """
}
