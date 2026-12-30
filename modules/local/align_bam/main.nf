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
    // Each default applies unless it is given in the ext arguments, as fgumi rejects repeated options
    def skip_tc_tags = zipper_args =~ /(^|\s)--skip-(tc|pa)-tags/ ? '' : '--skip-tc-tags true'
    // fgumi spills to the system temp dir by default
    def tmp_dir = sort_args =~ /(^|\s)(-T|--tmp-dir)/ ? '' : '-T .'
    // bwa-mem3 holds the index in the same task: give the sort a quarter of the memory, for all threads together
    def per_thread = sort_args =~ /(^|\s)--memory-per-thread/ ? '' : '--memory-per-thread false'
    def max_memory = task.memory && per_thread && !(sort_args =~ /(^|\s)(-m|--max-memory)/)
        ? "--max-memory ${(task.memory.toMega() * 0.25).toLong()}M"
        : ''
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
            ${tmp_dir} \\
            ${per_thread} \\
            ${max_memory} \\
            ${sort_args}"""
    """
    INDEX=\$(find -L ./ -name '*.amb' ! -name '*.meth.amb' | sed 's/\\.amb\$//')
    [ -n "\$INDEX" ] || { echo "ERROR: no BWA-MEM3 index (*.amb) in ${index}, check --bwamem3 or the bwamem3 entry of --genome" >&2; exit 1; }
    [ "\$(printf '%s\\n' "\$INDEX" | wc -l)" -eq 1 ] || { echo "ERROR: more than one index in ${index}, check --bwamem3 or the bwamem3 entry of --genome:" \$INDEX >&2; exit 1; }
    [ -f "\$INDEX.bwt.2bit.64" ] || { echo "ERROR: \$INDEX.bwt.2bit.64 is missing, was the index built with 'bwa index' or for methylation only? Check --bwamem3 or the bwamem3 entry of --genome" >&2; exit 1; }
    grep -q '^@SQ' ${dict} || { echo "ERROR: ${dict} has no sequences, check --dict" >&2; exit 1; }

    # fgumi zipper takes the sequences from the dict without comparing them: -H makes bwa-mem3 number them as in the dict
    fgumi \\
        fastq \\
        --input ${unmapped_bam} \\
        ${fastq_args} \\
        | bwa-mem3 \\
            mem \\
            --bam=0 \\
            -p \\
            -t ${task.cpus} \\
            -K 150000000 \\
            -Y \\
            -H ${dict} \\
            ${bwa_args} \\
            "\$INDEX" \\
            - \\
        | fgumi \\
            zipper \\
            --unmapped ${unmapped_bam} \\
            --reference ${fasta} \\
            --tags-to-reverse Consensus \\
            --tags-to-revcomp Consensus \\
            ${skip_tc_tags} \\
            ${output} \\
            ${zipper_args} ${sort_command} || {
        # When a tool was killed for its memory use, report that, so that the task is retried with more memory
        rc=\$? status=("\${PIPESTATUS[@]}")
        for s in "\${status[@]}"; do [ "\$s" -ne 137 ] || exit 137; done
        exit "\$rc"
    }
    """

    stub:
    def prefix = task.ext.prefix ?: "${meta.id}"
    def bam_index = sort_order == 'coordinate' ? "touch ${prefix}.mapped.bam.bai" : ''
    """
    touch ${prefix}.mapped.bam
    ${bam_index}
    """
}
