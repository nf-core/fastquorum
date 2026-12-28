include { ALIGN_BAM } from '../../modules/local/align_bam/main'

process MAKE_ALIGNMENT_INPUTS {
    conda "${moduleDir}/../../modules/nf-core/samtools/faidx/environment.yml"
    container 'community.wave.seqera.io/library/htslib_samtools:1.23.1--5b6bb4ede7e612e5'

    input:
    val dict_order

    output:
    path 'reads.bam', emit: bam
    tuple path('reference.fa'), path('reference.fa.fai'), path('reference.dict'), emit: reference

    script:
    // Random sequences with a fixed seed, so that each read has a single origin: chr2:101-200 and chr2:301-400
    def random = new Random(42)
    def (chr1, chr2) = [3000, 2000].collect { length -> (1..length).collect { _i -> 'ACGT'[random.nextInt(4)] }.join('') }
    def read1 = chr2.substring(100, 200)
    def read2 = chr2.substring(300, 400).reverse().tr('ACGT', 'TGCA')
    def quality = 'I' * 100
    def order = dict_order == 'reversed' ? 'chr2 chr1' : 'chr1 chr2'
    def dict_command = dict_order == 'empty' ? 'echo @HD > reference.dict' : "samtools faidx reference.fa ${order} | samtools dict -o reference.dict -"
    """
    printf '>chr1\\n${chr1}\\n>chr2\\n${chr2}\\n' > reference.fa
    samtools faidx reference.fa
    ${dict_command}
    printf '@HD\\tVN:1.6\\tSO:queryname\\n@RG\\tID:A\\tSM:sample\\tLB:library\\n' > reads.sam
    printf 'pair\\t77\\t*\\t0\\t0\\t*\\t*\\t0\\t0\\t${read1}\\t${quality}\\tRG:Z:A\\n' >> reads.sam
    printf 'pair\\t141\\t*\\t0\\t0\\t*\\t*\\t0\\t0\\t${read2}\\t${quality}\\tRG:Z:A\\n' >> reads.sam
    samtools view --no-PG -b -o reads.bam reads.sam
    """
}

process MAKE_ALIGNMENT_INDEX {
    conda "${moduleDir}/../../modules/local/align_bam/environment.yml"
    container 'community.wave.seqera.io/library/bwa-mem3_fgumi:a471e8e04d2dc663'

    input:
    tuple path(fasta), path(fai), path(dict)
    val index_type

    output:
    path 'index', emit: index

    script:
    """
    mkdir index
    cp ${fasta} index/reference.fa
    bwa-mem3 index index/reference.fa
    case '${index_type}' in
        meth) cp index/reference.fa.amb index/reference.fa.meth.amb ;;
        empty) rm index/reference.fa.* ;;
        two) cp index/reference.fa.amb index/other.fa.amb ;;
        bwa) rm index/reference.fa.bwt.2bit.64 ;;
    esac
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
    index_type
    dict_order
    sort_order

    main:
    MAKE_ALIGNMENT_INPUTS(dict_order)
    MAKE_ALIGNMENT_INDEX(MAKE_ALIGNMENT_INPUTS.out.reference, index_type)
    ALIGN_BAM(
        MAKE_ALIGNMENT_INPUTS.out.bam.map { bam -> [[id: 'sample'], bam] },
        MAKE_ALIGNMENT_INPUTS.out.reference.map { fasta, fai, dict -> [[id: 'reference'], fasta, fai, dict] },
        MAKE_ALIGNMENT_INDEX.out.index.map { index -> [[id: 'reference'], index] },
        sort_order,
    )
    READ_ALIGNMENT_RECORDS(ALIGN_BAM.out.bam)

    emit:
    sam = READ_ALIGNMENT_RECORDS.out.sam
}
