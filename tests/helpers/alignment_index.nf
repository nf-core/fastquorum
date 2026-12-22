include { ALIGN_BAM } from '../../modules/local/align_bam/main'

process MAKE_ALIGNMENT_INPUTS {
    conda "${moduleDir}/../../modules/nf-core/samtools/faidx/environment.yml"
    container 'community.wave.seqera.io/library/htslib_samtools:1.23.1--5b6bb4ede7e612e5'

    output:
    path 'reads.bam', emit: bam
    tuple path('reference.fa'), path('reference.fa.fai'), path('reference.dict'), emit: reference

    script:
    """
    printf '>chr1\\n' > reference.fa
    printf 'ACGT%.0s' {1..250} >> reference.fa
    printf '\\n' >> reference.fa
    samtools faidx reference.fa
    samtools dict -o reference.dict reference.fa
    printf '@HD\\tVN:1.6\\tSO:queryname\\n@RG\\tID:A\\tSM:sample\\tLB:library\\n' > reads.sam
    printf 'pair\\t77\\t*\\t0\\t0\\t*\\t*\\t0\\t0\\tACGTACGTACGTACGTACGTACGTACGTACGTACGTACGT\\tIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIII\\tRG:Z:A\\n' >> reads.sam
    printf 'pair\\t141\\t*\\t0\\t0\\t*\\t*\\t0\\t0\\tACGTACGTACGTACGTACGTACGTACGTACGTACGTACGT\\tIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIIII\\tRG:Z:A\\n' >> reads.sam
    samtools view --no-PG -b -o reads.bam reads.sam
    """
}

process MAKE_ALIGNMENT_INDEX {
    conda "${moduleDir}/../../modules/local/align_bam/environment.yml"
    container 'community.wave.seqera.io/library/bwa-mem3_fgumi:a471e8e04d2dc663'

    input:
    tuple path(fasta), path(fai), path(dict)
    val extra_index

    output:
    path 'index', emit: index

    script:
    """
    mkdir index
    cp ${fasta} index/reference.fa
    bwa-mem3 index index/reference.fa
    if [ '${extra_index}' = 'meth' ]; then
        cp index/reference.fa.amb index/reference.fa.meth.amb
    fi
    """
}

process READ_ALIGNMENT_RECORDS {
    conda "${moduleDir}/../../modules/nf-core/samtools/faidx/environment.yml"
    container 'community.wave.seqera.io/library/htslib_samtools:1.23.1--5b6bb4ede7e612e5'

    input:
    tuple val(meta), path(bam)

    output:
    path 'records.sam', emit: sam

    script:
    """
    samtools view --no-PG '${bam}' > records.sam
    """
}

workflow ALIGNMENT_INDEX_REGRESSION {
    take:
    extra_index

    main:
    MAKE_ALIGNMENT_INPUTS()
    MAKE_ALIGNMENT_INDEX(MAKE_ALIGNMENT_INPUTS.out.reference, extra_index)
    ALIGN_BAM(
        MAKE_ALIGNMENT_INPUTS.out.bam.map { bam -> [[id: 'sample'], bam] },
        MAKE_ALIGNMENT_INPUTS.out.reference.map { fasta, fai, dict -> [[id: 'reference'], fasta, fai, dict] },
        MAKE_ALIGNMENT_INDEX.out.index.map { index -> [[id: 'reference'], index] },
        'none',
    )
    READ_ALIGNMENT_RECORDS(ALIGN_BAM.out.bam)

    emit:
    sam = READ_ALIGNMENT_RECORDS.out.sam
}
